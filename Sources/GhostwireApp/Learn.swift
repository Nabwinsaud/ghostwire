import Foundation

/// Plain-English explanations shown in Learn mode, so students understand what they are looking at.
enum Learn {
    static func method(_ m: String) -> String {
        switch m.uppercased() {
        case "GET": "GET asks the server for something (a page, an image, some data). It shouldn't change anything."
        case "POST": "POST sends data to the server — a login form, a comment, an upload. It usually changes something."
        case "PUT": "PUT replaces a resource on the server with what you send."
        case "PATCH": "PATCH updates part of a resource on the server."
        case "DELETE": "DELETE asks the server to remove a resource. Test whether you're really allowed to!"
        case "OPTIONS": "OPTIONS asks what is allowed. Browsers send it automatically before cross-site requests (CORS preflight)."
        case "HEAD": "HEAD is like GET but only returns headers, no body."
        default: "\(m) is a less common HTTP method."
        }
    }

    static func status(_ code: Int?) -> String {
        guard let code else { return "No response: the request failed before the server answered." }
        switch code {
        case 200: return "200 OK — the server did what you asked."
        case 201: return "201 Created — something new was created on the server."
        case 204: return "204 No Content — success, but nothing to send back."
        case 301, 308: return "\(code) Moved Permanently — the page lives at the URL in the Location header now."
        case 302, 303, 307: return "\(code) Redirect — the browser is sent to the URL in the Location header (common after login)."
        case 304: return "304 Not Modified — your browser's cached copy is still fine, so no body is sent."
        case 400: return "400 Bad Request — the server couldn't understand the request. Interesting when you tamper with input!"
        case 401: return "401 Unauthorized — you're not logged in, or your token is missing/expired."
        case 403: return "403 Forbidden — the server knows who you are, but you're not allowed. Try other users' IDs to test access control."
        case 404: return "404 Not Found — nothing at this URL."
        case 405: return "405 Method Not Allowed — try a different HTTP method."
        case 429: return "429 Too Many Requests — you hit a rate limit."
        case 500: return "500 Internal Server Error — the server crashed handling this. Unexpected input causing 500s is a classic bug hint."
        case 502, 503, 504: return "\(code) — a server in the middle (gateway/load balancer) couldn't get a good answer."
        default:
            switch code {
            case 100..<200: return "\(code) — informational response."
            case 200..<300: return "\(code) — success."
            case 300..<400: return "\(code) — redirect."
            case 400..<500: return "\(code) — client error: something about the request was wrong or not allowed."
            default: return "\(code) — server error."
            }
        }
    }

    static func header(_ name: String) -> String? { headers[name.lowercased()] }

    private static let headers: [String: String] = [
        "host": "Which website this request is for. One server can host many sites.",
        "user-agent": "Identifies your browser and OS. Servers sometimes behave differently per browser.",
        "accept": "Which content types the browser is happy to receive.",
        "accept-language": "Your preferred languages.",
        "accept-encoding": "Compression the browser supports (gzip, br). Ghostwire removes it so bodies stay readable.",
        "cookie": "Cookies the browser sends back — often your session. Whoever has this cookie is logged in as you.",
        "set-cookie": "The server storing a cookie in your browser. Check for HttpOnly, Secure and SameSite flags.",
        "authorization": "Credentials, e.g. 'Bearer <token>'. Steal this and you can act as the user.",
        "content-type": "What format the body is in (HTML, JSON, form data…).",
        "content-length": "Size of the body in bytes.",
        "origin": "Which site started this request. Used for CORS and CSRF protection.",
        "referer": "The page you came from. Can leak private URLs to other sites.",
        "location": "Where a redirect sends you. Watch for open redirects you can control.",
        "cache-control": "How long browsers and proxies may cache this response.",
        "connection": "Whether to keep the network connection open for more requests.",
        "server": "Software the server says it runs. Version numbers here can reveal known vulnerabilities.",
        "x-powered-by": "Framework the server runs on. Usually best hidden — it helps attackers.",
        "strict-transport-security": "HSTS: forces the browser to always use HTTPS for this site.",
        "content-security-policy": "CSP: limits which scripts can run. A strong CSP makes XSS much harder.",
        "x-frame-options": "Stops other sites putting this page in an iframe (prevents clickjacking).",
        "x-content-type-options": "'nosniff' stops the browser guessing file types, which blocks some attacks.",
        "access-control-allow-origin": "CORS: which other sites may read this response. '*' or reflecting any origin can be dangerous.",
        "access-control-allow-credentials": "CORS: whether other sites may send cookies. Risky together with a permissive origin.",
        "x-requested-with": "Often 'XMLHttpRequest' — marks a request made by JavaScript.",
        "upgrade-insecure-requests": "The browser prefers HTTPS versions of links.",
        "sec-fetch-site": "Browser tells the server if the request is same-site or cross-site.",
        "sec-fetch-mode": "Browser tells the server how the request was made (navigate, cors, no-cors).",
        "sec-fetch-dest": "What the response will be used for (document, image, script…).",
        "etag": "A fingerprint of the content, used for caching.",
        "date": "When the server sent the response.",
        "vary": "Which request headers change the response — matters for caching bugs.",
        "transfer-encoding": "How the body is framed on the wire (e.g. chunked).",
        "www-authenticate": "The server asking for credentials (shown with a 401).",
    ]

    /// Response headers that protect users. Missing ones are worth noting in a report.
    static let securityHeaders = [
        ("Strict-Transport-Security", "Without HSTS, an attacker on the network could downgrade users to HTTP."),
        ("Content-Security-Policy", "Without CSP, any XSS bug can run any script."),
        ("X-Frame-Options", "Without it (or CSP frame-ancestors), the page may be clickjackable."),
        ("X-Content-Type-Options", "Without 'nosniff', browsers may misinterpret files."),
    ]
}
