// Native modal choosers, compiled only into the desktop webview module.
// Result is a malloc-owned UTF-8 path; status 0=cancelled, -1=error, 1=selected.
#ifndef VULPI_DIALOGS_NATIVE_H
#define VULPI_DIALOGS_NATIVE_H
#include <stdlib.h>
#include <string.h>

static char *vulpi_dialog_copy(const char *text) {
    if (!text || !*text) return NULL;
    size_t len = strnlen(text, 65536);
    if (len == 65536) return NULL;
    size_t n = len + 1;
    char *out = (char *)calloc(n, 1);
    if (out) {
        for (size_t i = 0; i < n; ++i) out[i] = text[i];
    }
    return out;
}
static void vulpi_dialog_free(char *text) { free(text); }

#if defined(_WIN32)
#include <windows.h>
#include <shobjidl.h>
static wchar_t *vulpi_dialog_wide(const char *text) {
    int n = MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, text, -1, NULL, 0);
    if (n <= 0) return NULL;
    wchar_t *out = (wchar_t *)calloc((size_t)n, sizeof(wchar_t));
    if (out && !MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, text, -1, out, n)) {
        free(out); out = NULL;
    }
    return out;
}
static char *vulpi_dialog_pick(int kind, const char *title, int *status) {
    *status = -1;
    HRESULT hr = CoInitializeEx(NULL, COINIT_APARTMENTTHREADED);
    if (FAILED(hr)) return NULL;
    IFileDialog *dialog = NULL;
    IShellItem *item = NULL;
    PWSTR path = NULL;
    char *out = NULL;
    wchar_t *wide_title = NULL;
    hr = CoCreateInstance(kind == 1 ? &CLSID_FileSaveDialog : &CLSID_FileOpenDialog,
        NULL, CLSCTX_INPROC_SERVER, &IID_IFileDialog, (void **)&dialog);
    if (FAILED(hr) || !dialog) goto done;
    FILEOPENDIALOGOPTIONS flags = 0;
    if (FAILED(dialog->lpVtbl->GetOptions(dialog, &flags))) goto done;
    flags |= FOS_FORCEFILESYSTEM | FOS_NOCHANGEDIR | FOS_PATHMUSTEXIST;
    if (kind == 0) flags |= FOS_FILEMUSTEXIST;
    if (kind == 1) flags |= FOS_OVERWRITEPROMPT;
    if (kind == 2) flags |= FOS_PICKFOLDERS;
    if (FAILED(dialog->lpVtbl->SetOptions(dialog, flags))) goto done;
    if (*title) {
        wide_title = vulpi_dialog_wide(title);
        if (!wide_title || FAILED(dialog->lpVtbl->SetTitle(dialog, wide_title))) goto done;
    }
    hr = dialog->lpVtbl->Show(dialog, GetActiveWindow());
    if (hr == HRESULT_FROM_WIN32(ERROR_CANCELLED)) { *status = 0; goto done; }
    if (FAILED(hr) || FAILED(dialog->lpVtbl->GetResult(dialog, &item)) || !item) goto done;
    if (FAILED(item->lpVtbl->GetDisplayName(item, SIGDN_FILESYSPATH, &path)) || !path) goto done;
    int n = WideCharToMultiByte(CP_UTF8, WC_ERR_INVALID_CHARS, path, -1, NULL, 0, NULL, NULL);
    if (n > 1) {
        out = (char *)calloc((size_t)n, 1);
        if (out && !WideCharToMultiByte(CP_UTF8, WC_ERR_INVALID_CHARS, path, -1, out, n, NULL, NULL)) {
            free(out); out = NULL;
        }
    }
    if (out) *status = 1;
done:
    free(wide_title);
    if (path) CoTaskMemFree(path);
    if (item) item->lpVtbl->Release(item);
    if (dialog) dialog->lpVtbl->Release(dialog);
    CoUninitialize();
    return out;
}
#elif defined(__APPLE__)
#import <Cocoa/Cocoa.h>
static char *vulpi_dialog_pick(int kind, const char *title, int *status) {
    *status = -1;
    if (![NSThread isMainThread] || CGMainDisplayID() == 0) return NULL;
    @autoreleasepool {
        if ([NSApplication sharedApplication] == nil) return NULL;
        NSSavePanel *panel;
        if (kind == 1) {
            panel = [NSSavePanel savePanel];
        } else {
            NSOpenPanel *open = [NSOpenPanel openPanel];
            open.canChooseFiles = kind == 0;
            open.canChooseDirectories = kind == 2;
            open.allowsMultipleSelection = NO;
            panel = open;
        }
        if (!panel) return NULL;
        if (*title) {
            NSString *caption = [NSString stringWithUTF8String:title];
            if (!caption) return NULL;
            panel.title = caption;
        }
        NSModalResponse response = [panel runModal];
        if (response == NSModalResponseCancel) { *status = 0; return NULL; }
        if (response != NSModalResponseOK || !panel.URL.isFileURL) return NULL;
        char *out = vulpi_dialog_copy(panel.URL.path.UTF8String);
        if (out) *status = 1;
        return out;
    }
}
#elif defined(__linux__)
#include <gtk/gtk.h>
static char *vulpi_dialog_pick(int kind, const char *title, int *status) {
    *status = -1;
    if (!g_utf8_validate(title, -1, NULL) || !gtk_init_check(NULL, NULL)) return NULL;
    GtkWindow *parent = NULL;
    GList *windows = gtk_window_list_toplevels();
    for (GList *p = windows; p; p = p->next) {
        if (gtk_window_is_active(GTK_WINDOW(p->data))) { parent = GTK_WINDOW(p->data); break; }
    }
    g_list_free(windows);
    GtkFileChooserAction action = kind == 1 ? GTK_FILE_CHOOSER_ACTION_SAVE :
        kind == 2 ? GTK_FILE_CHOOSER_ACTION_SELECT_FOLDER : GTK_FILE_CHOOSER_ACTION_OPEN;
    GtkWidget *dialog = gtk_file_chooser_dialog_new(*title ? title :
        kind == 1 ? "Save file" : kind == 2 ? "Choose folder" : "Open file",
        parent, action, "_Cancel", GTK_RESPONSE_CANCEL,
        kind == 1 ? "_Save" : "_Select", GTK_RESPONSE_ACCEPT, NULL);
    if (!dialog) return NULL;
    gtk_file_chooser_set_local_only(GTK_FILE_CHOOSER(dialog), TRUE);
    if (kind == 1) gtk_file_chooser_set_do_overwrite_confirmation(GTK_FILE_CHOOSER(dialog), TRUE);
    int response = gtk_dialog_run(GTK_DIALOG(dialog));
    char *out = NULL;
    if (response == GTK_RESPONSE_ACCEPT) {
        char *path = gtk_file_chooser_get_filename(GTK_FILE_CHOOSER(dialog));
        char *utf8 = path ? g_filename_to_utf8(path, -1, NULL, NULL, NULL) : NULL;
        out = vulpi_dialog_copy(utf8);
        g_free(utf8);
        g_free(path);
        if (out) *status = 1;
    } else if (response == GTK_RESPONSE_CANCEL || response == GTK_RESPONSE_DELETE_EVENT) {
        *status = 0;
    }
    gtk_widget_destroy(dialog);
    return out;
}
#endif
#endif
