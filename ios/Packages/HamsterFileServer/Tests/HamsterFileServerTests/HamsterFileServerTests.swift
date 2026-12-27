import CryptoKit
import Foundation
import GCDWebServers
import XCTest
import ZIPFoundation
@testable import HamsterFileServer

final class HamsterFileServerTests: XCTestCase {
    func testExample() throws {
        // XCTest Documentation
        // https://developer.apple.com/documentation/xctest

        // Defining Test Cases and Test Methods
        // https://developer.apple.com/documentation/xctest/defining_test_cases_and_test_methods
    }
}

final class FileServerPasswordTests: XCTestCase {
    private final class Login: NSObject, URLSessionTaskDelegate {
        let password: String?
        init(password: String?) { self.password = password }

        func urlSession(_ session: URLSession, task: URLSessionTask, didReceive challenge: URLAuthenticationChallenge,
                        completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
            guard let password, challenge.previousFailureCount == 0,
                  challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodHTTPDigest else {
                return completionHandler(.performDefaultHandling, nil)
            }
            completionHandler(.useCredential, URLCredential(user: FileServer.userName, password: password, persistence: .none))
        }
    }

    private func send(_ method: String, _ path: String, port: UInt, password: String?,
                      authorization: String? = nil) -> (status: Int?, body: String, challenge: String?) {
        let session = URLSession(configuration: .ephemeral, delegate: Login(password: password), delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        var request = URLRequest(url: URL(string: "http://127.0.0.1:\(port)\(path)")!, timeoutInterval: 10)
        request.httpMethod = method
        request.setValue(authorization, forHTTPHeaderField: "Authorization")
        let done = expectation(description: method + path)
        var result: (Int?, String, String?) = (nil, "", nil)
        session.dataTask(with: request) { data, response, error in
            if let error { print("\(method) \(path): \(error)") }
            let response = response as? HTTPURLResponse
            result = (response?.statusCode, String(decoding: data ?? Data(), as: UTF8.self),
                      response?.value(forHTTPHeaderField: "WWW-Authenticate"))
            done.fulfill()
        }.resume()
        wait(for: [done], timeout: 15)
        return result
    }

    func testEveryRouteNeedsThePasswordOfThisRun() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let file = root.appendingPathComponent("fixture.txt")
        try Data("fixture-content".utf8).write(to: file)
        let server = FileServer(port: 0, publicDirectory: root)
        defer {
            server.shutdown()
            try? FileManager.default.removeItem(at: root)
        }

        let first = FileServer.makePassword()
        try server.start(password: first)
        var port = server.activePort
        XCTAssertGreaterThan(port, 0)
        let routes = [("GET", "/"), ("GET", "/api/resources/"), ("GET", "/api/usage/"), ("GET", "/api/raw/fixture.txt"),
                      ("POST", "/api/tus/new.txt"), ("PATCH", "/api/tus/new.txt"), ("DELETE", "/api/resources/fixture.txt")]
        for password in [nil, "wrong"] {
            for (method, path) in routes {
                let answer = send(method, path, port: port, password: password)
                XCTAssertEqual(answer.status, 401, "\(method) \(path)")
                XCTAssertFalse(answer.body.contains("fixture"))
            }
        }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.path), ["fixture.txt"])
        let list = send("GET", "/api/resources/", port: port, password: first)
        XCTAssertEqual(list.status, 200)
        XCTAssertTrue(list.body.contains("fixture.txt"))

        server.shutdown()
        let second = FileServer.makePassword()
        try server.start(password: second)
        port = server.activePort
        XCTAssertEqual(send("GET", "/api/resources/", port: port, password: first).status, 401)
        XCTAssertEqual(send("DELETE", "/api/resources/fixture.txt", port: port, password: second).status, 200)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
    }

    func testUnknownUserNameCannotReplaceThePassword() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let server = FileServer(port: 0, publicDirectory: root)
        defer {
            server.shutdown()
            try? FileManager.default.removeItem(at: root)
        }
        try server.start(password: "secret")
        let path = "/api/resources/"
        let challenge = try XCTUnwrap(send("GET", path, port: server.activePort, password: nil).challenge)
        let parts = challenge.components(separatedBy: "\"")
        XCTAssertGreaterThan(parts.count, 3)
        let (realm, nonce) = (parts[1], parts[3])

        func md5(_ text: String) -> String {
            Insecure.MD5.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
        }
        func status(user: String, secret: String) -> Int? {
            let answer = md5("\(secret):\(nonce):\(md5("GET:" + path))")
            let header = "Digest username=\"\(user)\", realm=\"\(realm)\", nonce=\"\(nonce)\", uri=\"\(path)\", response=\"\(answer)\""
            return send("GET", path, port: server.activePort, password: nil, authorization: header).status
        }
        // The first line shows that the header made here is a valid one.
        XCTAssertEqual(status(user: FileServer.userName, secret: md5("\(FileServer.userName):\(realm):secret")), 200)
        XCTAssertEqual(status(user: "nobody", secret: "(null)"), 401)
        XCTAssertEqual(status(user: "nobody", secret: md5("nobody:\(realm):secret")), 401)
        XCTAssertEqual(status(user: FileServer.userName, secret: "(null)"), 401)
    }

    func testPasswordsAreLongAndDifferent() {
        let passwords = (0 ..< 200).map { _ in FileServer.makePassword() }
        XCTAssertEqual(Set(passwords).count, passwords.count)
        XCTAssertTrue(passwords.allSatisfy { $0.count == 8 && $0.allSatisfy { !"0o1il".contains($0) } })
    }
}

final class PublicFilePathsTests: XCTestCase {
    private var folder: URL!
    private var root: URL!
    private var sibling: URL!
    private var paths: PublicFilePaths!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        root = folder.appendingPathComponent("public", isDirectory: true)
        sibling = folder.appendingPathComponent("public-evil", isDirectory: true)
        for directory in [root!, sibling!] {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        }
        paths = PublicFilePaths(root: root)
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: folder)
    }

    func testNormalPathsAndRootAlias() throws {
        let name = "配置 100%.yaml"
        let expected = root.resolvingSymlinksInPath().appendingPathComponent("inbox").appendingPathComponent(name)
        let resolved = try XCTUnwrap(paths.resolve(routePath: "/inbox/" + name))
        XCTAssertEqual(resolved.path, expected.path)
        XCTAssertEqual(paths.resolve(routePath: "/")?.path, paths.root.path)

        let alias = folder.appendingPathComponent("root-alias")
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: root)
        let aliasedPaths = PublicFilePaths(root: alias)
        XCTAssertEqual(aliasedPaths.root.path, paths.root.path)
        XCTAssertEqual(aliasedPaths.resolve(routePath: "/inbox/" + name)?.path, resolved.path)
        if paths.root.path.hasPrefix("/private/var/") {
            let varAlias = URL(fileURLWithPath: String(paths.root.path.dropFirst("/private".count)), isDirectory: true)
            XCTAssertEqual(PublicFilePaths(root: varAlias).resolve(routePath: "/inbox/" + name)?.path, resolved.path)
        }
    }

    func testRejectsTraversalEncodedAndAbsolutePaths() throws {
        for path in ["/../public-evil", "/%2e%2E/public-evil",
                     "/nested/%252E%252E/file", "/nested%2f../file", "//var", "/./"] {
            XCTAssertNil(paths.resolve(routePath: path))
        }
        for name in [sibling.path, sibling.absoluteString, "%2Fprivate%2Fvar", "../public-evil/file", "%2e%2e/file", ""] {
            XCTAssertNil(paths.resolve(routePath: "/", appending: name))
        }
        let siblingName = sibling.lastPathComponent
        XCTAssertTrue(FileManager.default.fileExists(atPath: sibling.path))
        let inRootURL = try XCTUnwrap(paths.resolve(routePath: "/" + siblingName))
        XCTAssertEqual(inRootURL.deletingLastPathComponent().path, paths.root.path)
        XCTAssertFalse(FileManager.default.fileExists(atPath: inRootURL.path))
        XCTAssertNil(paths.downloadItems(routePath: "/", names: "exists.txt,../public-evil/other.txt"))
        XCTAssertEqual(paths.downloadItems(routePath: "/inbox", names: "a.txt,b.txt")?.count, 2)
        XCTAssertNil(paths.resolve(routePath: "/", allowRoot: false))
        XCTAssertNil(paths.resolve(routePath: "", allowRoot: false))
    }

    func testRejectsFileDirectoryAndDanglingLinksBeforeUse() throws {
        let outsideFile = sibling.appendingPathComponent("private.txt")
        try Data("fixture".utf8).write(to: outsideFile)
        let links = [
            ("outside-file", outsideFile),
            ("outside-dir", sibling!),
            ("missing", sibling.appendingPathComponent("not-created.txt")),
        ]
        for (name, destination) in links {
            try FileManager.default.createSymbolicLink(at: root.appendingPathComponent(name), withDestinationURL: destination)
            XCTAssertNil(paths.resolve(routePath: "/" + name))
        }
        XCTAssertNil(paths.resolve(routePath: "/outside-dir/new/subfile.txt"))
        XCTAssertNil(paths.downloadItems(routePath: "/", names: "outside-file"))
        let directory = try XCTUnwrap(paths.item(routePath: "/"))
        XCTAssertTrue(try paths.children(of: directory).isEmpty)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: sibling.path), ["private.txt"])
    }

    func testArchiveFiltersExternalLinksAtEveryDepth() throws {
        let nested = root.appendingPathComponent("nested", isDirectory: true)
        try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)
        let allowed = nested.appendingPathComponent("allowed.txt")
        try Data("public".utf8).write(to: allowed)
        let outside = sibling.appendingPathComponent("private.txt")
        try Data("fixture".utf8).write(to: outside)
        try FileManager.default.createSymbolicLink(at: nested.appendingPathComponent("other"), withDestinationURL: outside)
        try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("sibling"), withDestinationURL: sibling)

        let selections: [String?] = [nil, "nested"]
        for (index, names) in selections.enumerated() {
            let items = try XCTUnwrap(paths.downloadItems(routePath: "/", names: names))
            let output = folder.appendingPathComponent("result-\(index).zip")
            try paths.makeArchive(items: items, at: output)
            let archive = try Archive(url: output, accessMode: .read)
            let files = archive.map(\.path)
            XCTAssertTrue(files.contains { $0.hasSuffix("nested/allowed.txt") })
            XCTAssertTrue(files.allSatisfy { !$0.contains("other") && !$0.contains("sibling") && !$0.contains("private.txt") })
        }
    }

    func testListingAndArchiveUseNamesFromDirectoryAlias() throws {
        let files = FileManager.default
        let nested = root.appendingPathComponent("nested", isDirectory: true)
        try files.createDirectory(at: nested, withIntermediateDirectories: true)
        try Data("public".utf8).write(to: nested.appendingPathComponent("allowed.txt"))

        let outside = sibling.appendingPathComponent("private.txt")
        try Data("fixture".utf8).write(to: outside)
        try files.createSymbolicLink(at: nested.appendingPathComponent("outside-file"), withDestinationURL: outside)
        try files.createSymbolicLink(at: root.appendingPathComponent("outside-dir"), withDestinationURL: sibling)

        let alias = folder.appendingPathComponent("public-alias", isDirectory: true)
        try files.createSymbolicLink(at: alias, withDestinationURL: root)
        let actualRoot = paths.root.path
        let actualNested = paths.root.appendingPathComponent("nested").path
        let aliasPaths = PublicFilePaths(root: root, directoryNames: { path in
            switch path {
            case actualRoot:
                return try files.contentsOfDirectory(atPath: alias.path)
            case actualNested:
                return try files.contentsOfDirectory(atPath: alias.appendingPathComponent("nested").path)
            default:
                XCTFail("Unexpected directory enumerated")
                return []
            }
        })
        XCTAssertNotEqual(alias.path, aliasPaths.root.path)
        let directory = try XCTUnwrap(aliasPaths.item(routePath: "/"))
        let children = try aliasPaths.children(of: directory)
        XCTAssertEqual(children.map(\.url.path), [actualNested])
        let nestedItem = try XCTUnwrap(children.first)
        XCTAssertEqual(try aliasPaths.children(of: nestedItem).map(\.url.lastPathComponent), ["allowed.txt"])

        let items = try XCTUnwrap(aliasPaths.downloadItems(routePath: "/", names: nil))
        let output = folder.appendingPathComponent("alias.zip")
        try aliasPaths.makeArchive(items: items, at: output)
        let archive = try Archive(url: output, accessMode: .read)
        XCTAssertEqual(Set(archive.map(\.path)), Set([
            "public/", "public/nested/", "public/nested/allowed.txt",
        ]))
    }

    func testExistingHandlersRefuseExternalLinksAndRootDeletion() throws {
        let server = FileServer(port: 0, publicDirectory: root)
        try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("outside"), withDestinationURL: sibling)
        func request(_ method: String, _ path: String, query: [String: String] = [:]) -> GCDWebServerRequest {
            GCDWebServerRequest(method: method, url: URL(string: "http://localhost")!,
                                headers: [:], path: path, query: query)
        }

        XCTAssertEqual(server.usageHandler(request("GET", "/api/usage/outside"))?.statusCode, 403)
        XCTAssertEqual(server.resourcesHandler(request("GET", "/api/resources/outside"))?.statusCode, 403)
        XCTAssertEqual(server.uploadFileHandler(request("POST", "/api/resources/outside/nested/"))?.statusCode, 403)
        XCTAssertEqual(server.uploadFileHandler(request("POST", "/api/tus/outside/file"))?.statusCode, 403)
        XCTAssertEqual(server.tusHeadHandler(request("HEAD", "/api/tus/outside/file"))?.statusCode, 403)
        XCTAssertEqual(server.tusHeadHandler(request("GET", "/api/tus/outside/file"))?.statusCode, 403)
        XCTAssertEqual(server.tusPatchHandler(request("PATCH", "/api/tus/outside/file"))?.statusCode, 403)
        XCTAssertEqual(server.download(request("GET", "/api/raw/outside"))?.statusCode, 403)
        XCTAssertEqual(server.download(request("GET", "/api/raw/", query: ["files": "ok.txt,outside"]))?.statusCode, 403)
        XCTAssertEqual(server.deleteFileHandler(request("DELETE", "/api/resources/outside"))?.statusCode, 403)
        XCTAssertEqual(server.deleteFileHandler(request("DELETE", "/api/resources/"))?.statusCode, 403)
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: sibling.path).isEmpty)

        XCTAssertEqual(server.uploadFileHandler(request("POST", "/api/tus/normal/"))?.statusCode, 200)
        let directory = root.appendingPathComponent("normal")
        let file = directory.appendingPathComponent("fixture.txt")
        try Data("abc".utf8).write(to: file)
        XCTAssertEqual(server.resourcesHandler(request("GET", "/api/resources/normal"))?.statusCode, 200)
        XCTAssertEqual(server.tusHeadHandler(request("HEAD", "/api/tus/normal/fixture.txt"))?.statusCode, 200)
        XCTAssertEqual(server.deleteFileHandler(request("DELETE", "/api/resources/normal/fixture.txt"))?.statusCode, 200)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
    }
}
