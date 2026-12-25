# sunmao.http

HTTP requests to hosts declared in the manifest.

Manifest: `"permissions": ["http"]`, and every host the plugin contacts under
`"hosts"`:

```json
{
  "permissions": ["http"],
  "hosts": ["api.example.com", "*.example.org", "localhost"]
}
```

- An entry is a host name only: no scheme, port or path. Any port is allowed.
- `"*.example.org"` matches every subdomain at any depth (`a.example.org`,
  `a.b.example.org`) but not `example.org` itself; list that separately.
  `"*"` and `"*.com"` are not accepted.
- International names must be in punycode (`xn--...`), in the manifest and in
  the URL.
- Do not list a wildcard over a domain that many people share, such as
  `*.github.io`: it allows all of them.
- An invalid entry is ignored, with a warning in the plugin's log.

## request(url, options?) -> Promise<response>

| Option | Default | |
| --- | --- | --- |
| `method` | `"GET"` | `GET`, `HEAD`, `POST`, `PUT`, `PATCH`, `DELETE` or `OPTIONS` |
| `headers` | none | object of strings |
| `body` | none | a string, or an object/array that is sent as JSON |
| `timeout` | `30` | seconds for the whole request, at most 300 |

An object or array body sets `Content-Type: application/json` unless
`headers` has a `Content-Type`. For a string body, set it yourself.

The response:

| Field | |
| --- | --- |
| `status` | number, for example `200` |
| `ok` | `true` for 200 to 299 |
| `headers` | object, all names in lowercase |
| `text` | the body as a string |
| `json` | the body parsed as JSON, or `null` if it is not JSON |

`text` and `json` are plain values, not functions as in browsers.

```js
const response = await sunmao.http.request("https://api.example.com/items", {
  method: "POST",
  headers: { Authorization: "Bearer " + token },
  body: { name: "one" },
});
if (!response.ok) throw new Error(`HTTP ${response.status}: ${response.text}`);
console.log(response.json.id);
```

`await` works only inside an `async` function; there is no top-level `await`.

### Errors

The promise resolves for every HTTP status, 404 and 500 included: check `ok`.
It rejects, and never throws synchronously, when:

- `host "..." is not allowed: add it to "hosts" in manifest.json`
- `url must use https; http is only allowed for localhost and 127.0.0.1`
  (those two must be listed in `hosts` as well)
- `url must be an absolute URL ...`, `url must not contain a user name or
  password ...`, `url must contain a plain host name ...`
- `method ...`, `headers ...`, `body ...`, `timeout ...` or `options ...` is
  invalid; the message says what is expected
- `request failed: ...`: no connection, `timed out after N seconds`, `the
  response is larger than 10 MB`, or `redirect refused: ...`

## Limits

- Redirects are followed only to hosts that `hosts` allows. If a service
  redirects elsewhere, list that host too. Custom headers may be sent along
  to the new host.
- Bodies are text. There is no way to send or receive binary data.
- No streaming, WebSockets, or cancelling a request. Requests still running
  when the plugin is reloaded are cancelled.
- No cookies are kept and nothing is cached. To use a cookie, read
  `set-cookie` and send a `Cookie` header.
- `Host`, `Content-Length`, `Transfer-Encoding`, `Connection`, `Keep-Alive`,
  `Upgrade`, `TE`, `Trailer` and `Proxy-*` headers cannot be set.
- `body` is refused with `GET` and `HEAD`.
- `URL` and `URLSearchParams` do not exist in plugins. Build query strings
  with `encodeURIComponent`.
