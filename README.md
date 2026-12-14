# Ghostwire

A fast, native macOS intercepting proxy for web and API security testing, built in Swift.
Everything runs locally: the proxy listens only on 127.0.0.1 and nothing is sent anywhere.

- Capture HTTP and HTTPS traffic from a separate Chrome window or the whole Mac
- Streams traffic untouched; gzip, deflate and Brotli bodies are decoded for viewing only
- **Replay**: one click (⌘R) resends a request; edit it and press ⌘↩, every attempt is kept
- **New Request** (⌘N): write API requests from scratch
- **Learn mode** explains methods, status codes and headers in plain words

![Capturing traffic](docs/traffic.png)

**Replay**: edit any request and resend it with ⌘↩. Every attempt is kept.

![Replay](docs/replay.png)

## Install

```sh
brew install nabwinsaud/tap/ghostwire
```

Ghostwire is not notarized yet. On first launch macOS will block it: open
**System Settings → Privacy & Security** and click **Open Anyway**.

## Build from source

Needs macOS 14+ and Swift 6 (Xcode or Command Line Tools).

```sh
scripts/build-app.sh release      # builds build/Ghostwire.app
swift run ghostwire-selftest      # end-to-end checks (uses the network)
```

Ghostwire creates its own certificate authority in `~/Library/Application Support/Ghostwire`.
Only intercept traffic you are allowed to test.
