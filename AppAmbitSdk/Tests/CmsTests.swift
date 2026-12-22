import XCTest
@testable import AppAmbit

private final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var _completions = 0
    private var _errors: [Error] = []

    var completions: Int { lock.lock(); defer { lock.unlock() }; return _completions }
    var errors: [Error] { lock.lock(); defer { lock.unlock() }; return _errors }

    func completed() { lock.lock(); _completions += 1; lock.unlock() }
    func failed(_ error: Error) { lock.lock(); _errors.append(error); lock.unlock() }
}

final class CmsTests: XCTestCase {

    private var api: StubApiService!

    override func setUp() {
        super.setUp()
        api = StubApiService()
        Cms.initialize(apiService: api)
    }

    override func tearDown() {
        api = nil
        super.tearDown()
    }

    // MARK: - Query string

    func testEndpoint_KeepsBracketsLiteralInFilterNames() {
        let endpoint = CmsEndpoint(contentType: "sdk_test_items", queryItems: [
            ("filter[title]", "second"),
            ("filter[title][in]", "first,third"),
            ("filter[rank][gt]", "1"),
            ("filter[title][starts_with]", "th")
        ])
        XCTAssertEqual(
            endpoint.url,
            "/sdk_test_items?filter[title]=second&filter[title][in]=first%2Cthird&filter[rank][gt]=1&filter[title][starts_with]=th"
        )
    }

    func testEndpoint_EncodesReservedCharactersInValues() {
        let endpoint = CmsEndpoint(contentType: "items", queryItems: [("filter[title]", "a+b&c=[d] é")])
        // A literal + would be read as a space by the server, & and = would split the parameter.
        XCTAssertEqual(endpoint.url, "/items?filter[title]=a%2Bb%26c%3D%5Bd%5D%20%C3%A9")
    }

    func testEndpoint_SearchPath() {
        let endpoint = CmsEndpoint(contentType: "items", queryItems: [("q", "hello world")], isSearch: true)
        XCTAssertEqual(endpoint.url, "/items/search?q=hello%20world")
    }

    // Expected URLs come from the backend's ContentApiControllerTest; %2C decodes to the comma it splits on.
    func testQueryBuilder_MatchesBackendContract() {
        assertRequestURL("/blog_posts?filter[author]=Alice") { Cms.content("blog_posts").equals("author", "Alice").getList(completion: $0) }
        assertRequestURL("/blog_posts?filter[author][neq]=Alice") { Cms.content("blog_posts").notEquals("author", "Alice").getList(completion: $0) }
        assertRequestURL("/blog_posts?filter[views][gt]=150") { Cms.content("blog_posts").greaterThan("views", 150).getList(completion: $0) }
        assertRequestURL("/blog_posts?filter[views][gte]=150") { Cms.content("blog_posts").greaterThanOrEqual("views", 150).getList(completion: $0) }
        assertRequestURL("/blog_posts?filter[views][lt]=250") { Cms.content("blog_posts").lessThan("views", 250).getList(completion: $0) }
        assertRequestURL("/blog_posts?filter[views][lte]=250") { Cms.content("blog_posts").lessThanOrEqual("views", 250).getList(completion: $0) }
        assertRequestURL("/blog_posts?filter[title][contains]=Laravel") { Cms.content("blog_posts").contains("title", "Laravel").getList(completion: $0) }
        assertRequestURL("/blog_posts?filter[title][starts_with]=Introduction") { Cms.content("blog_posts").startsWith("title", "Introduction").getList(completion: $0) }
        assertRequestURL("/blog_posts?filter[author][in]=Alice%2CBob") { Cms.content("blog_posts").inList("author", ["Alice", "Bob"]).getList(completion: $0) }
        assertRequestURL("/blog_posts?filter[author][nin]=Alice%2CBob") { Cms.content("blog_posts").notInList("author", ["Alice", "Bob"]).getList(completion: $0) }
        assertRequestURL("/blog_posts?sort=title") { Cms.content("blog_posts").orderByAscending("title").getList(completion: $0) }
        assertRequestURL("/blog_posts?sort=-title") { Cms.content("blog_posts").orderByDescending("title").getList(completion: $0) }
        assertRequestURL("/blog_posts/search?q=test%20query") { Cms.content("blog_posts").search("test query").getList(completion: $0) }
        assertRequestURL("/blog_posts?per_page=5&page=2") { Cms.content("blog_posts").getPerPage(5).getPage(2).getList(completion: $0) }
    }

    private func assertRequestURL(_ expected: String, line: UInt = #line,
                                  _ send: (@escaping @Sendable ([JSONValue]) -> Void) -> Void) {
        waitAsync { done in send { _ in done() } }
        XCTAssertEqual(api.lastEndpoint(for: CmsEndpoint.self)?.url, expected, line: line)
    }

    // MARK: - Error delivery

    func testGetList_WithOnError_CallsOnlyOnErrorWithServerDetail() {
        api.stub(CmsEndpoint.self, result: ApiResult<[String: JSONValue]>.fail(
            .unknown,
            message: "HTTP 422: INVALID_FILTER: The field 'body' is not a valid filterable field",
            statusCode: 422
        ))
        let counter = Counter()

        waitAsync { done in
            Cms.content("items").equals("body", "x").getList(completion: { _ in
                counter.completed()
                done()
            }, onError: { error in
                counter.failed(error)
                done()
            })
        }

        XCTAssertEqual(counter.completions, 0)
        let error = counter.errors.first as NSError?
        XCTAssertEqual(error?.code, 422)
        XCTAssertTrue(error?.localizedDescription.contains("INVALID_FILTER") ?? false)
    }

    func testGetList_WithoutOnError_StillCompletesWithEmptyList() {
        api.stub(CmsEndpoint.self, result: ApiResult<[String: JSONValue]>.fail(.unknown, message: "HTTP 500"))
        let counter = Counter()

        waitAsync { done in
            Cms.content("items").getList { items in
                XCTAssertTrue(items.isEmpty)
                counter.completed()
                done()
            }
        }

        XCTAssertEqual(counter.completions, 1)
    }

    func testGetList_ObjC_ForwardsOnError() {
        api.stub(CmsEndpoint.self, result: ApiResult<[String: JSONValue]>.fail(.unknown, message: "HTTP 404", statusCode: 404))
        let counter = Counter()

        waitAsync { done in
            Cms.contentObjC("missing").getList(completion: { _ in
                counter.completed()
                done()
            }, onError: { error in
                counter.failed(error)
                done()
            })
        }

        XCTAssertEqual(counter.completions, 0)
        XCTAssertEqual((counter.errors.first as NSError?)?.code, 404)
    }
}
