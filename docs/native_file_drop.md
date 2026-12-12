# Native file drag and drop

Call `webview.open_file_drop_zone('Import files')` on the main UI
thread of a running desktop application. A separate native panel
accepts files or folders dragged from the desktop. Keep its handle
and call `zone.take()` from a UI timer. A result with found=false
means the inbox is empty. Call `zone.close()` on shutdown.

The Linux backend uses GTK text/uri-list, macOS uses AppKit's dragging
destination and file URL pasteboard, and Windows uses WM_DROPFILES
with DragQueryFileW. The inbox is bounded to 64 paths; additional paths
are dropped when full. Dismissing the panel hides it (or closes its
native window on macOS); close the handle to release the inbox and
open a new panel when needed.

Only local paths are accepted; Windows UNC and device paths are not
supported. Paths must fit within the UTF-8 size limit. Linux paths
that cannot be represented in UTF-8 are skipped. The implementation
does not read files, move files, grant scope permissions, or forward
paths to a web page. Treat every path as untrusted and authorize any
subsequent file operation independently. The host may emit its own
sanitized event to a trusted local frontend.

This initial implementation is a separate native drop panel, not
a drop target covering the webview surface. Drag-out, virtual files,
drop coordinates and automatic IPC events are not included.

Headless tests cover validation and closed-handle cleanup. For live
desktop verification, drag local files and folders (including
Unicode names) from the file manager, check that the host receives
the paths, dismiss and close the panel, and test queue limits and
remote URI rejection. Test both X11 and Wayland on Linux.
