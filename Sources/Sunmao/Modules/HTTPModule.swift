import Foundation
import JavaScriptCore

/// `sunmao.http`: HTTP requests to the hosts the plugin's manifest declares.
///
///     sunmao.http.request(url, {method, headers, body, timeout}) -> Promise<response>
///
/// This is a security boundary. A plugin may hold screen contents or
/// keystrokes, and the user judged it by the hosts in its manifest, so no
/// request may reach any other host. `HTTPAccess.check` decides, for the
/// initial URL and again for every redirect.
final class HTTPModule: HostModule {
    static let name = "http"
    static let permission: String? = "http"

    static let maximumBodySize = 10 * 1024 * 1024
    static let defaultTimeout: TimeInterval = 30
    static let maximumTimeout: TimeInterval = 300

    private let context: PluginContext
    private let hosts: [String]
    private let session: URLSession

    init(context: PluginContext) {
        self.context = context
        hosts = context.manifest.hosts ?? []

        // Nothing is shared with other plugins or kept between requests.
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.httpCookieAcceptPolicy = .never
        configuration.urlCredentialStorage = nil
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        session = URLSession(configuration: configuration)

        for host in hosts {
            if let problem = HTTPAccess.problem(withPattern: host) {
                context.log(.warn, "manifest.json: entry \"\(host)\" in \"hosts\" is ignored: \(problem)")
            }
        }
    }

    func install(into namespace: JSValue) {
        // Every failure, invalid arguments included, is a rejection, so that
        // `request(...).catch(...)` sees them all.
        namespace.setFunction("request") { [unowned self] arguments in
            self.context.makePromise(in: JSContext.current()) { settle in
                do {
                    let (request, timeout) = try self.makeRequest(arguments)
                    let task = self.session.dataTask(with: request)
                    let transfer = HTTPTransfer(hosts: self.hosts, settle: settle)
                    task.delegate = transfer
                    transfer.start(task, timeout: timeout, on: self.session.delegateQueue)
                } catch {
                    settle(.failure(error))
                }
            }
        }
    }

    func teardown() {
        session.invalidateAndCancel()
    }

    // MARK: Arguments

    private static let methods: Set<String> = ["GET", "HEAD", "POST", "PUT", "PATCH", "DELETE", "OPTIONS"]

    private func makeRequest(_ arguments: [JSValue]) throws -> (URLRequest, TimeInterval) {
        let string = try arguments.string(at: 0, "url")
        guard let url = URL(string: string), url.scheme != nil else {
            throw PluginError("url must be an absolute URL such as \"https://api.example.com/path\"")
        }
        try HTTPAccess.check(url, hosts: hosts)

        let options = arguments.value(at: 1)
        if let options, !options.isObject || options.isArray {
            throw PluginError("options must be an object: {method, headers, body, timeout}")
        }
        func option(_ name: String) -> JSValue? {
            [options?.objectForKeyedSubscript(name)].compactMap { $0 }.value(at: 0)
        }

        var request = URLRequest(url: url)
        request.httpShouldHandleCookies = false

        if let method = option("method") {
            guard method.isString, HTTPModule.methods.contains(method.toString().uppercased()) else {
                throw PluginError("method must be one of \(HTTPModule.methods.sorted().joined(separator: ", "))")
            }
            request.httpMethod = method.toString().uppercased()
        }

        if let headers = option("headers") {
            guard headers.isObject, !headers.isArray, let names = headers.toDictionary()?.keys else {
                throw PluginError("headers must be an object of strings")
            }
            for name in names.compactMap({ $0 as? String }) {
                guard let value = headers.objectForKeyedSubscript(name), value.isString || value.isNumber else {
                    throw PluginError("headers[\"\(name)\"] must be a string")
                }
                try HTTPAccess.checkHeader(name: name, value: value.toString())
                request.setValue(value.toString(), forHTTPHeaderField: name)
            }
        }

        if let body = option("body") {
            guard request.httpMethod != "GET", request.httpMethod != "HEAD" else {
                throw PluginError("body is not allowed with \(request.httpMethod ?? "GET"); set method, for example \"POST\"")
            }
            if body.isString {
                request.httpBody = Data(body.toString().utf8)
            } else {
                let json = body.isObject
                    ? body.context.objectForKeyedSubscript("JSON")?.invokeMethod("stringify", withArguments: [body])
                    : nil
                guard let json, json.isString else {
                    throw PluginError("body must be a string, or an object or array to send as JSON")
                }
                request.httpBody = Data(json.toString().utf8)
                if request.value(forHTTPHeaderField: "Content-Type") == nil {
                    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
                }
            }
        }

        var timeout = HTTPModule.defaultTimeout
        if let value = option("timeout") {
            guard value.isNumber, value.toDouble() > 0, value.toDouble() <= HTTPModule.maximumTimeout else {
                throw PluginError("timeout must be a number of seconds, more than 0 and at most \(Int(HTTPModule.maximumTimeout))")
            }
            timeout = value.toDouble()
        }
        request.timeoutInterval = timeout
        return (request, timeout)
    }
}

/// The rules for what a plugin may contact. Pure functions.
enum HTTPAccess {
    /// Throws unless a plugin whose manifest lists `hosts` may request `url`.
    ///
    /// Ports are free. The host is compared as the URL spells it, and anything
    /// but a plain ASCII name (percent escapes, trailing dots, IPv6 literals, Unicode)
    /// is refused rather than normalized, so this check and the networking
    /// stack cannot disagree about where a request goes.
    static func check(_ url: URL, hosts: [String]) throws {
        let scheme = url.scheme?.lowercased() ?? ""
        guard scheme == "https" || scheme == "http" else {
            throw PluginError("url must start with https://")
        }
        guard url.user(percentEncoded: true) == nil, url.password(percentEncoded: true) == nil else {
            throw PluginError("url must not contain a user name or password; send an Authorization header instead")
        }
        guard let host = url.host(percentEncoded: true), isHostName(host) else {
            throw PluginError("url must contain a plain host name; write international names in punycode (xn--...)")
        }
        guard hosts.contains(where: { matches(host: host, pattern: $0) }) else {
            throw PluginError("host \"\(host)\" is not allowed: add it to \"hosts\" in manifest.json")
        }
        guard scheme == "https" || ["localhost", "127.0.0.1"].contains(host.lowercased()) else {
            throw PluginError("url must use https; http is only allowed for localhost and 127.0.0.1")
        }
    }

    /// `pattern` is an entry of the manifest's `hosts`: an exact name, or
    /// `*.example.com` for any subdomain, at any depth, but not the apex.
    static func matches(host: String, pattern: String) -> Bool {
        guard isHostName(host), problem(withPattern: pattern) == nil else { return false }
        let host = host.lowercased()
        let pattern = pattern.lowercased()
        guard pattern.hasPrefix("*.") else { return host == pattern }
        // Keeps the dot. `host` has no leading dot, so a match has a label
        // in front of it.
        return host.hasSuffix(pattern.dropFirst())
    }

    /// Why a `hosts` entry can never match, or nil if it is fine.
    static func problem(withPattern pattern: String) -> String? {
        let isWildcard = pattern.hasPrefix("*.")
        let name = isWildcard ? String(pattern.dropFirst(2)) : pattern
        guard isHostName(name) else {
            return "expected a host name such as \"api.example.com\" or \"*.example.com\", without scheme, port or path"
        }
        // "*.com" would amount to the whole internet.
        guard !isWildcard || name.contains(".") else {
            return "a wildcard needs a domain, such as \"*.example.com\""
        }
        return nil
    }

    /// Letters, digits, `-` and `_` in dot-separated, non-empty labels. ASCII
    /// only: international names must be written in punycode.
    private static func isHostName(_ name: String) -> Bool {
        name.split(separator: ".", omittingEmptySubsequences: false).allSatisfy { label in
            !label.isEmpty && label.utf8.allSatisfy { byte in
                switch byte {
                case UInt8(ascii: "a")...UInt8(ascii: "z"), UInt8(ascii: "A")...UInt8(ascii: "Z"),
                     UInt8(ascii: "0")...UInt8(ascii: "9"), UInt8(ascii: "-"), UInt8(ascii: "_"):
                    true
                default:
                    false
                }
            }
        }
    }

    /// Headers that decide where a request goes or where it ends. A forged
    /// `Host` could reach another site behind the same CDN.
    private static let reservedHeaders: Set<String> = [
        "host", "content-length", "transfer-encoding", "connection", "keep-alive", "upgrade", "te", "trailer",
    ]

    static func checkHeader(name: String, value: String) throws {
        let symbols = Set("!#$%&'*+-.^_`|~".utf8)
        let isToken = !name.isEmpty && name.utf8.allSatisfy { byte in
            symbols.contains(byte) || (byte < 128 && Character(UnicodeScalar(byte)).isLetter)
                || (UInt8(ascii: "0")...UInt8(ascii: "9")).contains(byte)
        }
        guard isToken else {
            throw PluginError("headers: \"\(name)\" is not a valid header name")
        }
        guard !reservedHeaders.contains(name.lowercased()), !name.lowercased().hasPrefix("proxy-") else {
            throw PluginError("headers: \"\(name)\" is set by the host and cannot be changed")
        }
        guard !value.unicodeScalars.contains(where: { ($0.value < 32 && $0 != "\t") || $0.value == 127 }) else {
            throw PluginError("headers[\"\(name)\"] must not contain line breaks or control characters")
        }
    }
}

/// One request in flight. The session calls it on its serial delegate queue,
/// where all of its state lives.
private final class HTTPTransfer: NSObject, URLSessionDataDelegate {
    private let hosts: [String]
    private var settle: ((Result<Any?, Error>) -> Void)?
    private var data = Data()

    init(hosts: [String], settle: @escaping (Result<Any?, Error>) -> Void) {
        self.hosts = hosts
        self.settle = settle
    }

    func start(_ task: URLSessionTask, timeout: TimeInterval, on queue: OperationQueue) {
        // The request's own timeout restarts whenever data arrives, so a slow
        // trickle could keep it open forever.
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + timeout) { [weak self, weak task] in
            queue.addOperation {
                guard let self, let task else { return }
                self.fail(task, "timed out after \(timeout.formatted()) seconds")
            }
        }
        task.resume()
    }

    private func finish(_ result: Result<Any?, Error>) {
        settle?(result)
        settle = nil
        data = Data()
    }

    private func fail(_ task: URLSessionTask, _ message: String) {
        finish(.failure(PluginError("request failed: \(message)")))
        task.cancel()
    }

    func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void
    ) {
        do {
            guard let url = request.url else { throw PluginError("no URL") }
            try HTTPAccess.check(url, hosts: hosts)
            completionHandler(request)
        } catch {
            completionHandler(nil)
            fail(task, "redirect refused: \(error.localizedDescription)")
        }
    }

    func urlSession(
        _ session: URLSession, task: URLSessionTask, didReceive challenge: URLAuthenticationChallenge,
        completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
    ) {
        // Never sign in with the user's own identities (Kerberos tickets,
        // client certificates) on behalf of a plugin.
        let space = challenge.protectionSpace
        if space.authenticationMethod == NSURLAuthenticationMethodServerTrust || space.isProxy() {
            completionHandler(.performDefaultHandling, nil)
        } else {
            completionHandler(.rejectProtectionSpace, nil)
        }
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        guard settle != nil else { return }
        // Counted after decompression, so a small compressed body cannot
        // expand without bound.
        guard self.data.count + data.count <= HTTPModule.maximumBodySize else {
            fail(dataTask, "the response is larger than \(HTTPModule.maximumBodySize / 1024 / 1024) MB")
            return
        }
        self.data.append(data)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard settle != nil else { return }
        if let error {
            finish(.failure(PluginError("request failed: \(error.localizedDescription)")))
        } else if let response = task.response as? HTTPURLResponse {
            finish(.success(describe(response)))
        } else {
            finish(.failure(PluginError("request failed: not an HTTP response")))
        }
    }

    private func describe(_ response: HTTPURLResponse) -> [String: Any] {
        var headers: [String: String] = [:]
        for (name, value) in response.allHeaderFields {
            headers["\(name)".lowercased()] = "\(value)"
        }
        return [
            "status": response.statusCode,
            "ok": (200..<300).contains(response.statusCode),
            "headers": headers,
            "text": text(charset: response.textEncodingName),
            "json": (try? JSONSerialization.jsonObject(with: data, options: .fragmentsAllowed)) ?? NSNull(),
        ]
    }

    private func text(charset: String?) -> String {
        if let charset {
            let encoding = CFStringConvertIANACharSetNameToEncoding(charset as CFString)
            if encoding != kCFStringEncodingInvalidId,
               let text = String(
                   data: data, encoding: String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(encoding))) {
                return text
            }
        }
        return String(decoding: data, as: UTF8.self)
    }
}
