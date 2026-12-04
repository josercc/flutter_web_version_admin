# Local patches

Vendored from `desktop_webview_window` 0.3.2.

## macOS: inject document scripts into iframes

Upstream uses `WKUserScript(..., forMainFrameOnly: true)`, so auto-login JS
never runs inside QQ / 应用宝 `ptlogin` iframes.

Change in `WebViewLayoutController.swift`:

- `forMainFrameOnly: false`

## Ignore late callbacks after webview close

Closing the window can race with in-flight `onNavigationCompleted` /
history KVO events. Upstream asserts `webview != null` in debug and crashes
the method-call handler.

Changes:

- `lib/desktop_webview_window.dart`: drop the assert; return when the view is
  already gone (same as the existing null guard).
- `WebViewLayoutController.swift`: remove KVO observers / delegates in
  `destroy()` and skip observer callbacks after teardown.
