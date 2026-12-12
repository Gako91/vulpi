# Native menu example

Run from the repository root with the platform webview dependencies
installed, using the same V build setup as `examples/bridge-probe`:

```sh
v run examples/native_menus/
```

On Windows, precompile the WebView2 shim and build with `-cc gcc` as
described in the Windows smoke workflow; put the SDK loader DLL beside
the executable.

Select **File > Open** or **File > Recent > Recent document** and
check the displayed action ID. Save must be disabled. Right-click the
page and choose Copy; dismissing the popup must not change the action
ID. Close the window after selecting or dismissing a popup.

See [the menu API](../../webview/MENUS.md).
