import XCTest
@testable import ActionsWatcherCore

final class MonitorSummaryTests: XCTestCase {
    func testOnlyAVerifiedCalmIsGreen() {
        XCTAssertEqual(MonitorSummary().title, "Todo en verde")
        XCTAssertEqual(MonitorSummary(connection: .offline("x")), .offline)
        XCTAssertEqual(MonitorSummary(connection: .signedOut("x")), .signedOut)
        XCTAssertEqual(MonitorSummary(unreadable: 1), .partial(1))
        XCTAssertEqual(MonitorSummary(dismissed: 2).title, "Nada pendiente")
        XCTAssertEqual(MonitorSummary(hasRuns: false), .empty)
    }

    func testPriority() {
        XCTAssertEqual(MonitorSummary(connection: .offline("x"), urgent: 2, turns: 1, running: 3), .failures(2))
        XCTAssertEqual(MonitorSummary(connection: .offline("x"), turns: 1), .offline)
        XCTAssertEqual(MonitorSummary(turns: 1, unreadable: 1, running: 3), .turns(1))
        XCTAssertEqual(MonitorSummary(unreadable: 1, running: 3), .partial(1))
        XCTAssertEqual(MonitorSummary(retrying: 1, running: 1), .retrying(1))
        XCTAssertEqual(MonitorSummary(running: 3), .running(3))
    }

    func testCountsAgreeInNumber() {
        XCTAssertEqual(MonitorSummary(urgent: 1).title, "1 fallo")
        XCTAssertEqual(MonitorSummary(urgent: 2).title, "2 fallos")
        XCTAssertEqual(counted(1, "repositorio", "repositorios"), "1 repositorio")
        XCTAssertEqual(counted(0, "job", "jobs"), "0 jobs")
    }

    func testRepositoryKeepsItsOwnerOnlyWhenAmbiguous() {
        XCTAssertEqual(RepositoryLabel.short("acme/api", among: ["acme/api", "acme/web"]), "api")
        XCTAssertEqual(RepositoryLabel.short("acme/api", among: ["acme/api", "other/api"]), "acme/api")
        XCTAssertEqual(RepositoryLabel.short("acme/api", among: ["acme/api", "other/my-api"]), "api")
    }
}
