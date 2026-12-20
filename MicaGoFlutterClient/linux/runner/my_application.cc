#include "my_application.h"

#include <cstring>
#include <string>
#include <vector>

#include <flutter_linux/flutter_linux.h>
#ifdef USE_AYATANA_APPINDICATOR
#include <libayatana-appindicator/app-indicator.h>
#else
#include <libappindicator/app-indicator.h>
#endif
#ifdef GDK_WINDOWING_X11
#include <gdk/gdkx.h>
#endif

#include "flutter/generated_plugin_registrant.h"

struct _MyApplication {
  GtkApplication parent_instance;
  char** dart_entrypoint_arguments;
  FlMethodChannel* desktop_channel;
  GtkWindow* main_window;
  GtkWindow* settings_window;
  GtkWindow* media_window;
  AppIndicator* tray;
  guint main_redraw_idle_id;
  guint main_redraw_timeout_id;
  guint save_state_timeout_id;
  guint ready_timeout_id;
  gint saved_width;
  gint saved_height;
  gboolean saved_maximized;
  gboolean is_maximized;
  gboolean main_window_ready;
};

G_DEFINE_TYPE(MyApplication, my_application, GTK_TYPE_APPLICATION)

static void open_settings_window(MyApplication* self, const gchar* title);
static int64_t open_media_window(MyApplication* self, const gchar* title);

struct SecretServiceRequest {
  FlMethodCall* call;
  gboolean tried_kde;
};

static void secret_service_started(GObject* source, GAsyncResult* result,
                                   gpointer user_data) {
  auto* request = static_cast<SecretServiceRequest*>(user_data);
  auto* connection = G_DBUS_CONNECTION(source);
  g_autoptr(GError) error = nullptr;
  g_autoptr(GVariant) reply =
      g_dbus_connection_call_finish(connection, result, &error);
  if (reply == nullptr && !request->tried_kde &&
      g_error_matches(error, G_DBUS_ERROR, G_DBUS_ERROR_SERVICE_UNKNOWN)) {
    // Newer KDE installs activate KSecretD through this compatibility name.
    request->tried_kde = TRUE;
    g_dbus_connection_call(
        connection, "org.freedesktop.DBus", "/org/freedesktop/DBus",
        "org.freedesktop.DBus", "StartServiceByName",
        g_variant_new("(su)", "org.kde.secretservicecompat", 0),
        G_VARIANT_TYPE("(u)"), G_DBUS_CALL_FLAGS_NONE, 25000, nullptr,
        secret_service_started, request);
    return;
  }
  if (reply != nullptr) {
    fl_method_call_respond_success(request->call, nullptr, nullptr);
  } else {
    fl_method_call_respond_error(request->call, "SecretServiceUnavailable",
                                 "System credential storage is unavailable",
                                 nullptr, nullptr);
  }
  g_object_unref(request->call);
  delete request;
}

static gchar* pick_contact_file(GtkWindow* parent, const gchar* title) {
  g_autoptr(GtkFileChooserNative) dialog = gtk_file_chooser_native_new(
      title, parent, GTK_FILE_CHOOSER_ACTION_OPEN, nullptr, nullptr);
  gtk_native_dialog_set_modal(GTK_NATIVE_DIALOG(dialog), TRUE);
  GtkFileFilter* filter = gtk_file_filter_new();
  gtk_file_filter_set_name(filter, "vCard (*.vcf)");
  gtk_file_filter_add_pattern(filter, "*.vcf");
  gtk_file_filter_add_pattern(filter, "*.VCF");
  gtk_file_filter_add_mime_type(filter, "text/vcard");
  gtk_file_filter_add_mime_type(filter, "text/x-vcard");
  gtk_file_chooser_add_filter(GTK_FILE_CHOOSER(dialog), filter);
  gtk_file_chooser_set_filter(GTK_FILE_CHOOSER(dialog), filter);
  GtkFileFilter* all_files = gtk_file_filter_new();
  gtk_file_filter_set_name(all_files, "All files");
  gtk_file_filter_add_pattern(all_files, "*");
  gtk_file_chooser_add_filter(GTK_FILE_CHOOSER(dialog), all_files);
  const gint response = gtk_native_dialog_run(GTK_NATIVE_DIALOG(dialog));
  return response == GTK_RESPONSE_ACCEPT
             ? gtk_file_chooser_get_filename(GTK_FILE_CHOOSER(dialog))
             : nullptr;
}

static FlValue* pick_files(GtkWindow* parent, const gchar* title) {
  g_autoptr(GtkFileChooserNative) dialog = gtk_file_chooser_native_new(
      title, parent, GTK_FILE_CHOOSER_ACTION_OPEN, nullptr, nullptr);
  gtk_native_dialog_set_modal(GTK_NATIVE_DIALOG(dialog), TRUE);
  gtk_file_chooser_set_select_multiple(GTK_FILE_CHOOSER(dialog), TRUE);
  g_autoptr(FlValue) result = fl_value_new_list();
  if (gtk_native_dialog_run(GTK_NATIVE_DIALOG(dialog)) == GTK_RESPONSE_ACCEPT) {
    g_autoptr(GSList) filenames =
        gtk_file_chooser_get_filenames(GTK_FILE_CHOOSER(dialog));
    for (GSList* item = filenames; item != nullptr; item = item->next) {
      g_autofree gchar* path = static_cast<gchar*>(item->data);
      fl_value_append_take(result, fl_value_new_string(path));
    }
  }
  return g_steal_pointer(&result);
}

static constexpr size_t kMaxClipboardImageBytes = 50 * 1024 * 1024;

static FlValue* parse_clipboard_uri_paths(const gchar* raw, gsize length) {
  if (raw == nullptr || length == 0) return nullptr;
  g_autofree gchar* copy = g_strndup(raw, length);
  g_auto(GStrv) lines = g_strsplit(copy, "\n", -1);
  g_autoptr(FlValue) paths = fl_value_new_list();
  size_t count = 0;
  for (gchar** it = lines; it != nullptr && *it != nullptr; ++it) {
    gchar* line = g_strstrip(*it);
    if (*line == '\0' || line[0] == '#' || g_strcmp0(line, "copy") == 0 ||
        g_strcmp0(line, "cut") == 0) {
      continue;
    }
    g_autofree gchar* decoded = nullptr;
    if (g_str_has_prefix(line, "file://")) {
      decoded = g_filename_from_uri(line, nullptr, nullptr);
    } else if (line[0] == '/') {
      decoded = g_strdup(line);
    }
    if (decoded != nullptr && g_file_test(decoded, G_FILE_TEST_IS_REGULAR)) {
      fl_value_append_take(paths, fl_value_new_string(decoded));
      count++;
    }
  }
  if (count == 0) return nullptr;
  FlValue* map = fl_value_new_map();
  fl_value_set_string_take(map, "paths", g_steal_pointer(&paths));
  return map;
}

static FlValue* make_clipboard_image_result(const uint8_t* data, size_t length,
                                            const char* mime_type) {
  if (data == nullptr || length == 0 || length > kMaxClipboardImageBytes) {
    return nullptr;
  }
  FlValue* map = fl_value_new_map();
  fl_value_set_string_take(map, "bytes", fl_value_new_uint8_list(data, length));
  fl_value_set_string_take(
      map, "mimeType",
      fl_value_new_string(mime_type != nullptr ? mime_type : "image/png"));
  return map;
}

struct ClipboardAttachmentRequest {
  FlMethodCall* call = nullptr;
  GtkClipboard* clipboard = nullptr;
  GCancellable* cancellable = nullptr;
  guint timeout_id = 0;
  int inflight = 0;
  gboolean completed = FALSE;
  GdkAtom uri_atom = GDK_NONE;
  std::vector<std::string> image_mimes;
  size_t next_mime_index = 0;
  gboolean has_any_image = FALSE;
  gboolean allow_wl_paste_fallback = FALSE;
  std::string wl_paste_mime;
  gboolean wl_paste_is_uri = FALSE;
};

static void clipboard_release(ClipboardAttachmentRequest* req) {
  req->inflight--;
  if (req->completed && req->inflight <= 0) {
    g_clear_object(&req->call);
    g_clear_object(&req->cancellable);
    delete req;
  }
}

static void clipboard_finish(ClipboardAttachmentRequest* req, FlValue* result) {
  if (req->completed) {
    if (result != nullptr) fl_value_unref(result);
    return;
  }
  req->completed = TRUE;
  if (req->timeout_id != 0) {
    g_source_remove(req->timeout_id);
    req->timeout_id = 0;
  }
  if (req->cancellable != nullptr) {
    g_cancellable_cancel(req->cancellable);
  }
  g_autoptr(FlValue) owned = result;
  fl_method_call_respond_success(req->call, owned, nullptr);
}

static gboolean clipboard_request_timeout(gpointer user_data) {
  auto* req = static_cast<ClipboardAttachmentRequest*>(user_data);
  req->timeout_id = 0;
  clipboard_finish(req, nullptr);
  if (req->inflight <= 0) {
    g_clear_object(&req->call);
    g_clear_object(&req->cancellable);
    delete req;
  }
  return G_SOURCE_REMOVE;
}

static void clipboard_try_next_image(ClipboardAttachmentRequest* req);

static void on_wl_paste_data(GObject* source, GAsyncResult* result,
                             gpointer user_data) {
  auto* req = static_cast<ClipboardAttachmentRequest*>(user_data);
  g_autoptr(GBytes) stdout_bytes = nullptr;
  g_autoptr(GError) error = nullptr;
  gboolean ok = g_subprocess_communicate_finish(G_SUBPROCESS(source), result,
                                                &stdout_bytes, nullptr, &error);
  if (!req->completed && ok && stdout_bytes != nullptr &&
      g_subprocess_get_successful(G_SUBPROCESS(source))) {
    gsize size = 0;
    const auto* raw = static_cast<const uint8_t*>(
        g_bytes_get_data(stdout_bytes, &size));
    if (req->wl_paste_is_uri) {
      FlValue* parsed =
          parse_clipboard_uri_paths(reinterpret_cast<const gchar*>(raw), size);
      clipboard_finish(req, parsed);
    } else {
      clipboard_finish(
          req, make_clipboard_image_result(raw, size,
                                           req->wl_paste_mime.c_str()));
    }
  } else if (!req->completed) {
    clipboard_finish(req, nullptr);
  }
  clipboard_release(req);
}

static void on_wl_paste_types(GObject* source, GAsyncResult* result,
                              gpointer user_data) {
  auto* req = static_cast<ClipboardAttachmentRequest*>(user_data);
  g_autoptr(GBytes) stdout_bytes = nullptr;
  g_autoptr(GError) error = nullptr;
  gboolean ok = g_subprocess_communicate_finish(G_SUBPROCESS(source), result,
                                                &stdout_bytes, nullptr, &error);
  if (req->completed) {
    clipboard_release(req);
    return;
  }
  if (!ok || stdout_bytes == nullptr ||
      !g_subprocess_get_successful(G_SUBPROCESS(source))) {
    clipboard_finish(req, nullptr);
    clipboard_release(req);
    return;
  }

  gsize size = 0;
  const auto* raw = static_cast<const gchar*>(
      g_bytes_get_data(stdout_bytes, &size));
  g_autofree gchar* text = g_strndup(raw, size);
  g_auto(GStrv) lines = g_strsplit(text, "\n", -1);

  std::string chosen;
  gboolean is_uri = FALSE;
  static const char* kPreferredImages[] = {
      "image/png", "image/jpeg", "image/webp",
      "image/gif", "image/bmp",  "image/tiff",
  };
  for (gchar** it = lines; it != nullptr && *it != nullptr; ++it) {
    gchar* line = g_strstrip(*it);
    if (g_strcmp0(line, "x-special/gnome-copied-files") == 0 ||
        g_strcmp0(line, "text/uri-list") == 0) {
      chosen = line;
      is_uri = TRUE;
      break;
    }
  }
  if (chosen.empty()) {
    for (const char* preferred : kPreferredImages) {
      for (gchar** it = lines; it != nullptr && *it != nullptr; ++it) {
        if (g_strcmp0(g_strstrip(*it), preferred) == 0) {
          chosen = preferred;
          break;
        }
      }
      if (!chosen.empty()) break;
    }
  }

  if (chosen.empty()) {
    clipboard_finish(req, nullptr);
    clipboard_release(req);
    return;
  }

  g_autofree gchar* wl_paste = g_find_program_in_path("wl-paste");
  if (wl_paste == nullptr) {
    clipboard_finish(req, nullptr);
    clipboard_release(req);
    return;
  }

  req->wl_paste_mime = chosen;
  req->wl_paste_is_uri = is_uri;
  g_autoptr(GError) spawn_error = nullptr;
  g_autoptr(GSubprocess) proc = g_subprocess_new(
      static_cast<GSubprocessFlags>(G_SUBPROCESS_FLAGS_STDOUT_PIPE |
                                    G_SUBPROCESS_FLAGS_STDERR_SILENCE),
      &spawn_error, wl_paste, "--no-newline", "--type", chosen.c_str(),
      nullptr);
  if (proc == nullptr) {
    clipboard_finish(req, nullptr);
    clipboard_release(req);
    return;
  }
  req->inflight++;
  g_subprocess_communicate_async(proc, nullptr, req->cancellable,
                                 on_wl_paste_data, req);
  clipboard_release(req);
}

static void clipboard_try_wl_paste(ClipboardAttachmentRequest* req) {
  if (req->completed) return;
  if (!req->allow_wl_paste_fallback || g_getenv("WAYLAND_DISPLAY") == nullptr) {
    clipboard_finish(req, nullptr);
    return;
  }
  g_autofree gchar* wl_paste = g_find_program_in_path("wl-paste");
  if (wl_paste == nullptr) {
    clipboard_finish(req, nullptr);
    return;
  }
  g_autoptr(GError) error = nullptr;
  g_autoptr(GSubprocess) proc = g_subprocess_new(
      static_cast<GSubprocessFlags>(G_SUBPROCESS_FLAGS_STDOUT_PIPE |
                                    G_SUBPROCESS_FLAGS_STDERR_SILENCE),
      &error, wl_paste, "--list-types", nullptr);
  if (proc == nullptr) {
    clipboard_finish(req, nullptr);
    return;
  }
  req->inflight++;
  g_subprocess_communicate_async(proc, nullptr, req->cancellable,
                                 on_wl_paste_types, req);
}

static void on_clipboard_pixbuf(GtkClipboard*, GdkPixbuf* pixbuf,
                                gpointer user_data) {
  auto* req = static_cast<ClipboardAttachmentRequest*>(user_data);
  if (!req->completed) {
    if (pixbuf != nullptr) {
      g_autofree gchar* buffer = nullptr;
      gsize size = 0;
      g_autoptr(GError) error = nullptr;
      if (gdk_pixbuf_save_to_buffer(pixbuf, &buffer, &size, "png", &error,
                                    nullptr) &&
          size > 0 && size <= kMaxClipboardImageBytes) {
        clipboard_finish(
            req, make_clipboard_image_result(
                     reinterpret_cast<const uint8_t*>(buffer), size,
                     "image/png"));
        clipboard_release(req);
        return;
      }
    }
    clipboard_try_wl_paste(req);
  }
  clipboard_release(req);
}

static void on_clipboard_image_contents(GtkClipboard*,
                                        GtkSelectionData* selection,
                                        gpointer user_data) {
  auto* req = static_cast<ClipboardAttachmentRequest*>(user_data);
  if (!req->completed) {
    gint length = 0;
    const guchar* data =
        selection != nullptr
            ? gtk_selection_data_get_data_with_length(selection, &length)
            : nullptr;
    if (data != nullptr && length > 0 &&
        static_cast<size_t>(length) <= kMaxClipboardImageBytes) {
      const std::string& mime = req->image_mimes[req->next_mime_index - 1];
      clipboard_finish(req, make_clipboard_image_result(
                                data, static_cast<size_t>(length),
                                mime.c_str()));
      clipboard_release(req);
      return;
    }
    clipboard_try_next_image(req);
  }
  clipboard_release(req);
}

static void clipboard_try_next_image(ClipboardAttachmentRequest* req) {
  if (req->completed) return;
  if (req->next_mime_index < req->image_mimes.size()) {
    const std::string& mime = req->image_mimes[req->next_mime_index++];
    req->inflight++;
    gtk_clipboard_request_contents(
        req->clipboard, gdk_atom_intern(mime.c_str(), FALSE),
        on_clipboard_image_contents, req);
    return;
  }
  if (req->has_any_image) {
    req->inflight++;
    gtk_clipboard_request_image(req->clipboard, on_clipboard_pixbuf, req);
    return;
  }
  clipboard_try_wl_paste(req);
}

static void on_clipboard_uri_contents(GtkClipboard*,
                                      GtkSelectionData* selection,
                                      gpointer user_data) {
  auto* req = static_cast<ClipboardAttachmentRequest*>(user_data);
  if (!req->completed) {
    gint length = 0;
    const guchar* data =
        selection != nullptr
            ? gtk_selection_data_get_data_with_length(selection, &length)
            : nullptr;
    if (data != nullptr && length > 0) {
      FlValue* parsed = parse_clipboard_uri_paths(
          reinterpret_cast<const gchar*>(data), static_cast<gsize>(length));
      if (parsed != nullptr) {
        clipboard_finish(req, parsed);
        clipboard_release(req);
        return;
      }
    }
    clipboard_try_next_image(req);
  }
  clipboard_release(req);
}

static void on_clipboard_targets(GtkClipboard*, GdkAtom* atoms, gint n_atoms,
                                 gpointer user_data) {
  auto* req = static_cast<ClipboardAttachmentRequest*>(user_data);
  if (req->completed) {
    clipboard_release(req);
    return;
  }
  static const char* kPreferredImages[] = {
      "image/png", "image/jpeg", "image/webp",
      "image/gif", "image/bmp",  "image/tiff",
  };
  std::vector<std::string> offered;
  offered.reserve(n_atoms > 0 ? static_cast<size_t>(n_atoms) : 0);
  GdkAtom gnome_files = GDK_NONE;
  GdkAtom uri_list = GDK_NONE;
  for (gint i = 0; i < n_atoms; ++i) {
    g_autofree gchar* name = gdk_atom_name(atoms[i]);
    if (name == nullptr) continue;
    if (g_strcmp0(name, "x-special/gnome-copied-files") == 0) {
      gnome_files = atoms[i];
    } else if (g_strcmp0(name, "text/uri-list") == 0) {
      uri_list = atoms[i];
    } else if (g_str_has_prefix(name, "image/")) {
      req->has_any_image = TRUE;
      offered.emplace_back(name);
    }
  }
  for (const char* preferred : kPreferredImages) {
    for (const auto& item : offered) {
      if (item == preferred) {
        req->image_mimes.push_back(item);
        break;
      }
    }
  }
  req->uri_atom = gnome_files != GDK_NONE ? gnome_files : uri_list;
  // Only fall back to wl-paste when GTK got no targets at all (common on
  // Wayland-only screenshot tools) or when an advertised file/image target
  // failed to deliver data. Plain-text pastes return immediately without
  // spawning a helper process.
  req->allow_wl_paste_fallback =
      (n_atoms <= 0 || req->uri_atom != GDK_NONE || req->has_any_image);
  if (req->uri_atom != GDK_NONE) {
    req->inflight++;
    gtk_clipboard_request_contents(req->clipboard, req->uri_atom,
                                   on_clipboard_uri_contents, req);
  } else {
    clipboard_try_next_image(req);
  }
  clipboard_release(req);
}

static void read_clipboard_attachments_async(FlMethodCall* call) {
  GtkClipboard* clipboard = gtk_clipboard_get(GDK_SELECTION_CLIPBOARD);
  if (clipboard == nullptr) {
    fl_method_call_respond_success(call, nullptr, nullptr);
    return;
  }
  auto* req = new ClipboardAttachmentRequest();
  req->call = FL_METHOD_CALL(g_object_ref(call));
  req->clipboard = clipboard;
  req->cancellable = g_cancellable_new();
  req->timeout_id = g_timeout_add(2500, clipboard_request_timeout, req);
  req->inflight = 1;
  gtk_clipboard_request_targets(clipboard, on_clipboard_targets, req);
}

static gchar* save_file_dialog(GtkWindow* parent, const gchar* title,
                               const gchar* suggested_name) {
  g_autoptr(GtkFileChooserNative) dialog = gtk_file_chooser_native_new(
      title, parent, GTK_FILE_CHOOSER_ACTION_SAVE, nullptr, nullptr);
  gtk_native_dialog_set_modal(GTK_NATIVE_DIALOG(dialog), TRUE);
  gtk_file_chooser_set_do_overwrite_confirmation(GTK_FILE_CHOOSER(dialog),
                                                 TRUE);
  if (suggested_name != nullptr && suggested_name[0] != '\0') {
    gtk_file_chooser_set_current_name(GTK_FILE_CHOOSER(dialog), suggested_name);
  }
  const gint response = gtk_native_dialog_run(GTK_NATIVE_DIALOG(dialog));
  return response == GTK_RESPONSE_ACCEPT
             ? gtk_file_chooser_get_filename(GTK_FILE_CHOOSER(dialog))
             : nullptr;
}

static void set_window_title(GtkWindow* window, const gchar* title) {
  if (window == nullptr || title == nullptr) return;
  gtk_window_set_title(window, title);
  GtkWidget* titlebar = gtk_window_get_titlebar(window);
  if (titlebar != nullptr && GTK_IS_HEADER_BAR(titlebar)) {
    gtk_header_bar_set_title(GTK_HEADER_BAR(titlebar), title);
  }
}

static gchar* window_state_path() {
  return g_build_filename(g_get_user_config_dir(), "micago",
                          "window_state.ini", nullptr);
}

static void load_window_state(MyApplication* self) {
  self->saved_width = 1280;
  self->saved_height = 720;
  self->saved_maximized = FALSE;
  self->is_maximized = FALSE;
  self->main_window_ready = FALSE;
  g_autofree gchar* path = window_state_path();
  g_autoptr(GKeyFile) key_file = g_key_file_new();
  if (!g_key_file_load_from_file(key_file, path, G_KEY_FILE_NONE, nullptr)) {
    return;
  }
  g_autoptr(GError) width_err = nullptr;
  const gint width =
      g_key_file_get_integer(key_file, "main", "width", &width_err);
  if (width_err == nullptr && width >= 360 && width <= 7680) {
    self->saved_width = width;
  }
  g_autoptr(GError) height_err = nullptr;
  const gint height =
      g_key_file_get_integer(key_file, "main", "height", &height_err);
  if (height_err == nullptr && height >= 300 && height <= 4320) {
    self->saved_height = height;
  }
  g_autoptr(GError) max_err = nullptr;
  const gboolean maximized =
      g_key_file_get_boolean(key_file, "main", "maximized", &max_err);
  if (max_err == nullptr) {
    self->saved_maximized = maximized;
  }
}

static void capture_window_state(MyApplication* self) {
  if (self->main_window == nullptr || !self->main_window_ready ||
      !gtk_widget_get_visible(GTK_WIDGET(self->main_window)) ||
      !gtk_widget_get_mapped(GTK_WIDGET(self->main_window))) {
    return;
  }
  const gboolean maximized = gtk_window_is_maximized(self->main_window);
  self->is_maximized = maximized;
  self->saved_maximized = maximized;
  if (!maximized) {
    gint width = 0;
    gint height = 0;
    gtk_window_get_size(self->main_window, &width, &height);
    if (width >= 360 && height >= 300) {
      self->saved_width = width;
      self->saved_height = height;
    }
  }
}

static void save_window_state(MyApplication* self) {
  if (self->saved_width < 360 || self->saved_height < 300) return;
  g_autofree gchar* path = window_state_path();
  g_autofree gchar* dir = g_path_get_dirname(path);
  g_mkdir_with_parents(dir, 0700);
  g_autoptr(GKeyFile) key_file = g_key_file_new();
  g_key_file_set_integer(key_file, "main", "width", self->saved_width);
  g_key_file_set_integer(key_file, "main", "height", self->saved_height);
  g_key_file_set_boolean(key_file, "main", "maximized", self->saved_maximized);
  g_key_file_save_to_file(key_file, path, nullptr);
}

static void cancel_main_timers(MyApplication* self) {
  if (self->main_redraw_idle_id != 0) {
    g_source_remove(self->main_redraw_idle_id);
    self->main_redraw_idle_id = 0;
  }
  if (self->main_redraw_timeout_id != 0) {
    g_source_remove(self->main_redraw_timeout_id);
    self->main_redraw_timeout_id = 0;
  }
  if (self->save_state_timeout_id != 0) {
    g_source_remove(self->save_state_timeout_id);
    self->save_state_timeout_id = 0;
  }
  if (self->ready_timeout_id != 0) {
    g_source_remove(self->ready_timeout_id);
    self->ready_timeout_id = 0;
  }
}

static gboolean save_window_state_cb(gpointer user_data) {
  MyApplication* self = MY_APPLICATION(user_data);
  self->save_state_timeout_id = 0;
  save_window_state(self);
  return G_SOURCE_REMOVE;
}

static void schedule_save_window_state(MyApplication* self) {
  if (self->save_state_timeout_id != 0) {
    g_source_remove(self->save_state_timeout_id);
  }
  self->save_state_timeout_id =
      g_timeout_add(400, save_window_state_cb, self);
}

static void refresh_main_view(MyApplication* self) {
  if (self->main_window == nullptr ||
      !gtk_widget_get_visible(GTK_WIDGET(self->main_window)) ||
      !gtk_widget_get_mapped(GTK_WIDGET(self->main_window))) {
    return;
  }
  GtkWidget* child = gtk_bin_get_child(GTK_BIN(self->main_window));
  if (!FL_IS_VIEW(child)) return;

  gtk_widget_show(child);
  gtk_widget_queue_resize(child);
  gtk_widget_queue_draw(child);
  if (self->desktop_channel != nullptr) {
    g_autoptr(FlValue) arguments = fl_value_new_map();
    fl_value_set_string_take(arguments, "viewId",
                             fl_value_new_int(fl_view_get_id(FL_VIEW(child))));
    fl_method_channel_invoke_method(self->desktop_channel, "viewShown",
                                    arguments, nullptr, nullptr, nullptr);
  }
}

static gboolean main_redraw_idle_cb(gpointer user_data) {
  MyApplication* self = MY_APPLICATION(user_data);
  self->main_redraw_idle_id = 0;
  refresh_main_view(self);
  return G_SOURCE_REMOVE;
}

static gboolean main_redraw_timeout_cb(gpointer user_data) {
  MyApplication* self = MY_APPLICATION(user_data);
  self->main_redraw_timeout_id = 0;
  refresh_main_view(self);
  return G_SOURCE_REMOVE;
}

static void schedule_main_redraw(MyApplication* self) {
  if (self->main_redraw_idle_id != 0) {
    g_source_remove(self->main_redraw_idle_id);
    self->main_redraw_idle_id = 0;
  }
  if (self->main_redraw_timeout_id != 0) {
    g_source_remove(self->main_redraw_timeout_id);
    self->main_redraw_timeout_id = 0;
  }
  self->main_redraw_idle_id = g_idle_add(main_redraw_idle_cb, self);
  // Under KDE Wayland, xdg_toplevel configure and GL surface rebinding can
  // settle slightly after the initial map/show. Trigger one settled redraw so
  // FlView never remains stuck on the black background color.
  self->main_redraw_timeout_id =
      g_timeout_add(80, main_redraw_timeout_cb, self);
}

static void show_main_window(MyApplication* self) {
  if (self->main_window == nullptr) return;
  const gboolean was_hidden =
      !gtk_widget_get_visible(GTK_WIDGET(self->main_window));
  GtkWidget* child = gtk_bin_get_child(GTK_BIN(self->main_window));
  if (child != nullptr) {
    gtk_widget_show(child);
  }
  if (was_hidden) {
    // Hiding a GTK3 window on Wayland destroys its xdg_toplevel surface.
    // Re-apply the saved size and maximized state before mapping the new one.
    gtk_window_set_default_size(self->main_window, self->saved_width,
                                self->saved_height);
    gtk_window_resize(self->main_window, self->saved_width, self->saved_height);
  }
  gtk_widget_show(GTK_WIDGET(self->main_window));
  gtk_window_deiconify(self->main_window);
  gtk_window_present(self->main_window);
  if (was_hidden && self->saved_maximized) {
    gtk_window_maximize(self->main_window);
  }
  if (child != nullptr) {
    gtk_widget_grab_focus(child);
  }
  schedule_main_redraw(self);
}

static void quit_action(GSimpleAction*, GVariant*, gpointer application) {
  MyApplication* self = MY_APPLICATION(application);
  capture_window_state(self);
  save_window_state(self);
  g_application_quit(G_APPLICATION(application));
}

static void tray_open(GtkMenuItem*, gpointer user_data) {
  show_main_window(MY_APPLICATION(user_data));
}

static void tray_quit(GtkMenuItem*, gpointer user_data) {
  MyApplication* self = MY_APPLICATION(user_data);
  capture_window_state(self);
  save_window_state(self);
  g_application_quit(G_APPLICATION(self));
}

static void tray_connection_changed(AppIndicator*, gboolean connected,
                                    gpointer user_data) {
  MyApplication* self = MY_APPLICATION(user_data);
  if (!connected) show_main_window(self);
}

static void set_tray_enabled(MyApplication* self, gboolean enabled,
                             const gchar* open_label, const gchar* quit_label) {
  if (self->tray != nullptr) {
    app_indicator_set_status(self->tray, APP_INDICATOR_STATUS_PASSIVE);
    g_clear_object(&self->tray);
  }
  if (!enabled) {
    show_main_window(self);
    return;
  }
  // Keep the GTK3 Ayatana API used by the supported desktop builds.
  // Newer headers deprecate this constructor in favor of a separate GLib API.
  G_GNUC_BEGIN_IGNORE_DEPRECATIONS
  self->tray = app_indicator_new(APPLICATION_ID, APPLICATION_ID,
                                 APP_INDICATOR_CATEGORY_APPLICATION_STATUS);
  G_GNUC_END_IGNORE_DEPRECATIONS
  g_autofree gchar* executable = g_file_read_link("/proc/self/exe", nullptr);
  if (executable != nullptr) {
    g_autofree gchar* bundle_dir = g_path_get_dirname(executable);
    g_autofree gchar* icons = g_build_filename(
        bundle_dir, "data", "icons", "hicolor", "256x256", "apps", nullptr);
    app_indicator_set_icon_theme_path(self->tray, icons);
  }
  GtkWidget* menu = gtk_menu_new();
  GtkWidget* open = gtk_menu_item_new_with_label(open_label);
  GtkWidget* quit = gtk_menu_item_new_with_label(quit_label);
  g_signal_connect_object(open, "activate", G_CALLBACK(tray_open), self,
                          static_cast<GConnectFlags>(0));
  g_signal_connect_object(quit, "activate", G_CALLBACK(tray_quit), self,
                          static_cast<GConnectFlags>(0));
  gtk_menu_shell_append(GTK_MENU_SHELL(menu), open);
  gtk_menu_shell_append(GTK_MENU_SHELL(menu), quit);
  gtk_widget_show_all(menu);
  app_indicator_set_menu(self->tray, GTK_MENU(menu));
  app_indicator_set_secondary_activate_target(self->tray, open);
  g_signal_connect_object(self->tray, "connection-changed",
                          G_CALLBACK(tray_connection_changed), self,
                          static_cast<GConnectFlags>(0));
  app_indicator_set_status(self->tray, APP_INDICATOR_STATUS_ACTIVE);
}

static gboolean close_main_window(GtkWidget* window, GdkEvent*,
                                  gpointer user_data) {
  MyApplication* self = MY_APPLICATION(user_data);
  capture_window_state(self);
  save_window_state(self);
  gboolean connected = FALSE;
  if (self->tray != nullptr) {
    g_object_get(self->tray, "connected", &connected, nullptr);
  }
  if (connected) {
    if (self->settings_window != nullptr) {
      gtk_widget_destroy(GTK_WIDGET(self->settings_window));
    }
    if (self->media_window != nullptr) {
      gtk_widget_destroy(GTK_WIDGET(self->media_window));
    }
    gtk_widget_hide(window);
  } else {
    g_application_quit(G_APPLICATION(self));
  }
  return TRUE;
}

static void desktop_method_call(FlMethodChannel*, FlMethodCall* call,
                                gpointer user_data) {
  MyApplication* self = MY_APPLICATION(user_data);
  const gchar* method = fl_method_call_get_name(call);
  if (g_strcmp0(method, "show") == 0) {
    show_main_window(self);
    fl_method_call_respond_success(call, nullptr, nullptr);
  } else if (g_strcmp0(method, "ensureCredentialStorage") == 0) {
    GDBusConnection* connection =
        g_application_get_dbus_connection(G_APPLICATION(self));
    if (connection == nullptr) {
      fl_method_call_respond_error(call, "SecretServiceUnavailable",
                                   "Desktop session bus is unavailable",
                                   nullptr, nullptr);
      return;
    }
    auto* request =
        new SecretServiceRequest{FL_METHOD_CALL(g_object_ref(call)), FALSE};
    g_dbus_connection_call(connection, "org.freedesktop.DBus",
                           "/org/freedesktop/DBus", "org.freedesktop.DBus",
                           "StartServiceByName",
                           g_variant_new("(su)", "org.freedesktop.secrets", 0),
                           G_VARIANT_TYPE("(u)"), G_DBUS_CALL_FLAGS_NONE, 25000,
                           nullptr, secret_service_started, request);
  } else if (g_strcmp0(method, "setTrayEnabled") == 0) {
    FlValue* arguments = fl_method_call_get_args(call);
    if (arguments == nullptr ||
        fl_value_get_type(arguments) != FL_VALUE_TYPE_MAP) {
      fl_method_call_respond_error(call, "invalid_arguments",
                                   "Invalid tray settings", nullptr, nullptr);
      return;
    }
    FlValue* enabled = fl_value_lookup_string(arguments, "enabled");
    FlValue* open_label = fl_value_lookup_string(arguments, "openLabel");
    FlValue* quit_label = fl_value_lookup_string(arguments, "quitLabel");
    if (enabled == nullptr ||
        fl_value_get_type(enabled) != FL_VALUE_TYPE_BOOL ||
        open_label == nullptr ||
        fl_value_get_type(open_label) != FL_VALUE_TYPE_STRING ||
        quit_label == nullptr ||
        fl_value_get_type(quit_label) != FL_VALUE_TYPE_STRING) {
      fl_method_call_respond_error(call, "invalid_arguments",
                                   "Invalid tray settings", nullptr, nullptr);
      return;
    }
    set_tray_enabled(self, fl_value_get_bool(enabled),
                     fl_value_get_string(open_label),
                     fl_value_get_string(quit_label));
    fl_method_call_respond_success(call, nullptr, nullptr);
  } else if (g_strcmp0(method, "openSettings") == 0) {
    if (self->main_window == nullptr) {
      fl_method_call_respond_error(call, "window_unavailable",
                                   "Main window is unavailable", nullptr,
                                   nullptr);
      return;
    }
    FlValue* arguments = fl_method_call_get_args(call);
    FlValue* title = arguments != nullptr &&
                             fl_value_get_type(arguments) == FL_VALUE_TYPE_MAP
                         ? fl_value_lookup_string(arguments, "title")
                         : nullptr;
    open_settings_window(self, title != nullptr && fl_value_get_type(title) ==
                                                       FL_VALUE_TYPE_STRING
                                   ? fl_value_get_string(title)
                                   : "micaGO Settings");
    fl_method_call_respond_success(call, nullptr, nullptr);
  } else if (g_strcmp0(method, "pickContactFile") == 0) {
    GtkWindow* parent = self->settings_window != nullptr ? self->settings_window
                                                         : self->main_window;
    FlValue* arguments = fl_method_call_get_args(call);
    const gchar* title = arguments != nullptr && fl_value_get_type(arguments) ==
                                                     FL_VALUE_TYPE_STRING
                             ? fl_value_get_string(arguments)
                             : "Import contacts";
    g_autofree gchar* path = pick_contact_file(parent, title);
    g_autoptr(FlValue) result =
        path != nullptr ? fl_value_new_string(path) : fl_value_new_null();
    fl_method_call_respond_success(call, result, nullptr);
  } else if (g_strcmp0(method, "pickFiles") == 0) {
    FlValue* arguments = fl_method_call_get_args(call);
    const gchar* title = arguments != nullptr && fl_value_get_type(arguments) ==
                                                     FL_VALUE_TYPE_STRING
                             ? fl_value_get_string(arguments)
                             : "Choose files";
    g_autoptr(FlValue) result = pick_files(self->main_window, title);
    fl_method_call_respond_success(call, result, nullptr);
  } else if (g_strcmp0(method, "readClipboardAttachments") == 0) {
    read_clipboard_attachments_async(call);
  } else if (g_strcmp0(method, "closeSettings") == 0) {
    if (self->settings_window != nullptr) {
      gtk_widget_destroy(GTK_WIDGET(self->settings_window));
    }
    fl_method_call_respond_success(call, nullptr, nullptr);
  } else if (g_strcmp0(method, "openMedia") == 0) {
    if (self->main_window == nullptr) {
      fl_method_call_respond_error(call, "window_unavailable",
                                   "Main window is unavailable", nullptr,
                                   nullptr);
      return;
    }
    FlValue* arguments = fl_method_call_get_args(call);
    FlValue* title = arguments != nullptr &&
                             fl_value_get_type(arguments) == FL_VALUE_TYPE_MAP
                         ? fl_value_lookup_string(arguments, "title")
                         : nullptr;
    const int64_t view_id = open_media_window(
        self, title != nullptr && fl_value_get_type(title) == FL_VALUE_TYPE_STRING
                  ? fl_value_get_string(title)
                  : "micaGO");
    g_autoptr(FlValue) result = fl_value_new_int(view_id);
    fl_method_call_respond_success(call, result, nullptr);
  } else if (g_strcmp0(method, "closeMedia") == 0) {
    if (self->media_window != nullptr) {
      gtk_widget_destroy(GTK_WIDGET(self->media_window));
    }
    fl_method_call_respond_success(call, nullptr, nullptr);
  } else if (g_strcmp0(method, "setMainTitle") == 0) {
    FlValue* arguments = fl_method_call_get_args(call);
    if (arguments != nullptr &&
        fl_value_get_type(arguments) == FL_VALUE_TYPE_STRING) {
      set_window_title(self->main_window, fl_value_get_string(arguments));
    }
    fl_method_call_respond_success(call, nullptr, nullptr);
  } else if (g_strcmp0(method, "setMediaTitle") == 0) {
    FlValue* arguments = fl_method_call_get_args(call);
    if (arguments != nullptr &&
        fl_value_get_type(arguments) == FL_VALUE_TYPE_STRING) {
      set_window_title(self->media_window, fl_value_get_string(arguments));
    }
    fl_method_call_respond_success(call, nullptr, nullptr);
  } else if (g_strcmp0(method, "saveFile") == 0) {
    FlValue* arguments = fl_method_call_get_args(call);
    const gchar* title = "Save file";
    const gchar* suggested_name = nullptr;
    gboolean from_media = FALSE;
    if (arguments != nullptr &&
        fl_value_get_type(arguments) == FL_VALUE_TYPE_MAP) {
      FlValue* t = fl_value_lookup_string(arguments, "title");
      if (t != nullptr && fl_value_get_type(t) == FL_VALUE_TYPE_STRING) {
        title = fl_value_get_string(t);
      }
      FlValue* name = fl_value_lookup_string(arguments, "suggestedName");
      if (name != nullptr && fl_value_get_type(name) == FL_VALUE_TYPE_STRING) {
        suggested_name = fl_value_get_string(name);
      }
      FlValue* media = fl_value_lookup_string(arguments, "fromMedia");
      if (media != nullptr && fl_value_get_type(media) == FL_VALUE_TYPE_BOOL) {
        from_media = fl_value_get_bool(media);
      }
    }
    GtkWindow* parent = (from_media && self->media_window != nullptr)
                            ? self->media_window
                            : self->main_window;
    g_autofree gchar* path = save_file_dialog(parent, title, suggested_name);
    g_autoptr(FlValue) result =
        path != nullptr ? fl_value_new_string(path) : fl_value_new_null();
    fl_method_call_respond_success(call, result, nullptr);
  } else if (g_strcmp0(method, "copyImage") == 0) {
    FlValue* arguments = fl_method_call_get_args(call);
    if (arguments == nullptr ||
        fl_value_get_type(arguments) != FL_VALUE_TYPE_UINT8_LIST) {
      fl_method_call_respond_error(call, "invalid_arguments",
                                   "Image bytes are required", nullptr,
                                   nullptr);
      return;
    }
    const uint8_t* data = fl_value_get_uint8_list(arguments);
    const size_t length = fl_value_get_length(arguments);
    g_autoptr(GdkPixbufLoader) loader = gdk_pixbuf_loader_new();
    g_autoptr(GError) error = nullptr;
    if (!gdk_pixbuf_loader_write(loader, data, length, &error) ||
        !gdk_pixbuf_loader_close(loader, &error)) {
      fl_method_call_respond_error(
          call, "decode_failed",
          error != nullptr ? error->message : "Could not decode image", nullptr,
          nullptr);
      return;
    }
    GdkPixbuf* pixbuf = gdk_pixbuf_loader_get_pixbuf(loader);
    if (pixbuf == nullptr) {
      fl_method_call_respond_error(call, "decode_failed",
                                   "Could not decode image", nullptr, nullptr);
      return;
    }
    GtkClipboard* clipboard = gtk_clipboard_get(GDK_SELECTION_CLIPBOARD);
    gtk_clipboard_set_image(clipboard, pixbuf);
    fl_method_call_respond_success(call, nullptr, nullptr);
  } else if (g_strcmp0(method, "quit") == 0) {
    capture_window_state(self);
    save_window_state(self);
    fl_method_call_respond_success(call, nullptr, nullptr);
    g_application_quit(G_APPLICATION(self));
  } else {
    fl_method_call_respond_not_implemented(call, nullptr);
  }
}

// FlView configures text input per view. Forward native window focus as well,
// so Flutter restores the correct focus scope when switching between windows.
static void window_focus_changed(GObject* object, GParamSpec*,
                                 gpointer user_data) {
  MyApplication* self = MY_APPLICATION(user_data);
  GtkWindow* window = GTK_WINDOW(object);
  GtkWidget* child = gtk_bin_get_child(GTK_BIN(window));
  if (self->desktop_channel == nullptr || !FL_IS_VIEW(child)) {
    return;
  }
  g_autoptr(FlValue) arguments = fl_value_new_map();
  fl_value_set_string_take(arguments, "viewId",
                           fl_value_new_int(fl_view_get_id(FL_VIEW(child))));
  fl_value_set_string_take(arguments, "focused",
                           fl_value_new_bool(gtk_window_is_active(window)));
  fl_method_channel_invoke_method(self->desktop_channel, "viewFocus", arguments,
                                  nullptr, nullptr, nullptr);
}

static gboolean mark_main_window_ready_cb(gpointer user_data) {
  MyApplication* self = MY_APPLICATION(user_data);
  self->ready_timeout_id = 0;
  self->main_window_ready = TRUE;
  return G_SOURCE_REMOVE;
}

// Called when first Flutter frame received.
static void first_frame_cb(MyApplication* self, FlView* view) {
  GtkWindow* window = GTK_WINDOW(gtk_widget_get_toplevel(GTK_WIDGET(view)));
  if (window == self->main_window && !self->main_window_ready) {
    gtk_window_resize(window, self->saved_width, self->saved_height);
    gtk_window_present(window);
    if (self->saved_maximized) {
      gtk_window_maximize(window);
    }
    if (self->ready_timeout_id != 0) {
      g_source_remove(self->ready_timeout_id);
    }
    self->ready_timeout_id =
        g_timeout_add(300, mark_main_window_ready_cb, self);
    return;
  }
  gtk_window_present(window);
}

static gboolean main_window_map_event(GtkWidget*, GdkEvent*,
                                      gpointer user_data) {
  schedule_main_redraw(MY_APPLICATION(user_data));
  return FALSE;
}

static void main_window_size_allocate(GtkWidget* widget, GtkAllocation*,
                                      gpointer user_data) {
  MyApplication* self = MY_APPLICATION(user_data);
  if (!self->main_window_ready || !gtk_widget_get_visible(widget) ||
      !gtk_widget_get_mapped(widget)) {
    return;
  }
  const gboolean maximized = gtk_window_is_maximized(GTK_WINDOW(widget));
  self->is_maximized = maximized;
  if (maximized) return;
  gint width = 0;
  gint height = 0;
  gtk_window_get_size(GTK_WINDOW(widget), &width, &height);
  if (width >= 360 && height >= 300 &&
      (width != self->saved_width || height != self->saved_height)) {
    self->saved_width = width;
    self->saved_height = height;
    schedule_save_window_state(self);
  }
}

static gboolean main_window_state_event(GtkWidget*, GdkEventWindowState* event,
                                        gpointer user_data) {
  MyApplication* self = MY_APPLICATION(user_data);
  const GdkWindowState changed = event->changed_mask;
  const GdkWindowState state = event->new_window_state;
  self->is_maximized = (state & GDK_WINDOW_STATE_MAXIMIZED) != 0;
  if (self->main_window_ready && (changed & GDK_WINDOW_STATE_MAXIMIZED) != 0) {
    self->saved_maximized = self->is_maximized;
    schedule_save_window_state(self);
  }
  const gboolean unwithdrawn =
      (changed & GDK_WINDOW_STATE_WITHDRAWN) != 0 &&
      (state & GDK_WINDOW_STATE_WITHDRAWN) == 0;
  const gboolean deiconified =
      (changed & GDK_WINDOW_STATE_ICONIFIED) != 0 &&
      (state & GDK_WINDOW_STATE_ICONIFIED) == 0;
  if (unwithdrawn || deiconified) {
    schedule_main_redraw(self);
  }
  return FALSE;
}

static void main_window_destroyed(GtkWidget*, gpointer user_data) {
  MyApplication* self = MY_APPLICATION(user_data);
  save_window_state(self);
  cancel_main_timers(self);
  self->main_window = nullptr;
}

static void settings_window_destroyed(GtkWidget*, gpointer user_data) {
  MY_APPLICATION(user_data)->settings_window = nullptr;
}

static void media_window_destroyed(GtkWidget*, gpointer user_data) {
  MyApplication* self = MY_APPLICATION(user_data);
  self->media_window = nullptr;
  if (self->desktop_channel != nullptr) {
    fl_method_channel_invoke_method(self->desktop_channel, "mediaClosed",
                                    nullptr, nullptr, nullptr, nullptr);
  }
}

static void configure_window(GtkWindow* window, const gchar* title, gint width,
                             gint height) {
  gtk_window_set_title(window, title);
  g_signal_connect_object(
      window, "notify::is-active", G_CALLBACK(window_focus_changed),
      gtk_window_get_application(window), static_cast<GConnectFlags>(0));
  // Keep the icon available when running a relocatable bundle without
  // installing its hicolor theme resources. Wayland taskbars use the matching
  // desktop ID.
  g_autofree gchar* executable = g_file_read_link("/proc/self/exe", nullptr);
  if (executable != nullptr) {
    g_autofree gchar* bundle_dir = g_path_get_dirname(executable);
    g_autofree gchar* icon =
        g_build_filename(bundle_dir, "data", "icons", "hicolor", "256x256",
                         "apps", APPLICATION_ID ".png", nullptr);
    if (g_file_test(icon, G_FILE_TEST_IS_REGULAR)) {
      gtk_window_set_icon_from_file(window, icon, nullptr);
    }
  }

  // GNOME uses a GTK header bar. Other desktops (including KDE on Wayland)
  // should keep their window manager's decorations and button placement.
  const gchar* desktop = g_getenv("XDG_CURRENT_DESKTOP");
  g_auto(GStrv) desktops =
      g_strsplit(desktop != nullptr ? desktop : "", ":", -1);
  gboolean use_header_bar = g_strv_contains(desktops, "GNOME");
#ifdef GDK_WINDOWING_X11
  GdkScreen* screen = gtk_window_get_screen(window);
  if (GDK_IS_X11_SCREEN(screen)) {
    const gchar* wm_name = gdk_x11_screen_get_window_manager_name(screen);
    if (g_strcmp0(wm_name, "GNOME Shell") != 0) {
      use_header_bar = FALSE;
    }
  }
#endif
  if (use_header_bar) {
    GtkHeaderBar* header_bar = GTK_HEADER_BAR(gtk_header_bar_new());
    gtk_widget_show(GTK_WIDGET(header_bar));
    gtk_header_bar_set_title(header_bar, title);
    gtk_header_bar_set_show_close_button(header_bar, TRUE);
    gtk_window_set_titlebar(window, GTK_WIDGET(header_bar));
  }

  gtk_window_set_default_size(window, width, height);
}

// Implements GApplication::activate.
static void my_application_activate(GApplication* application) {
  MyApplication* self = MY_APPLICATION(application);
  // Reopening from the launcher should return to the existing conversation.
  if (self->main_window != nullptr) {
    show_main_window(self);
    return;
  }
  GtkWindow* window =
      GTK_WINDOW(gtk_application_window_new(GTK_APPLICATION(application)));

  load_window_state(self);
  self->main_window = window;
  g_signal_connect(window, "destroy", G_CALLBACK(main_window_destroyed), self);
  g_signal_connect(window, "delete-event", G_CALLBACK(close_main_window), self);
  g_signal_connect(window, "map-event", G_CALLBACK(main_window_map_event),
                   self);
  g_signal_connect(window, "size-allocate",
                   G_CALLBACK(main_window_size_allocate), self);
  g_signal_connect(window, "window-state-event",
                   G_CALLBACK(main_window_state_event), self);
  configure_window(window, "micaGO", self->saved_width, self->saved_height);

  g_autoptr(FlDartProject) project = fl_dart_project_new();
  fl_dart_project_set_dart_entrypoint_arguments(
      project, self->dart_entrypoint_arguments);

  FlView* view = fl_view_new(project);
  GdkRGBA background_color;
  // Background defaults to black, override it here if necessary, e.g. #00000000
  // for transparent.
  gdk_rgba_parse(&background_color, "#000000");
  fl_view_set_background_color(view, &background_color);
  gtk_widget_show(GTK_WIDGET(view));
  gtk_container_add(GTK_CONTAINER(window), GTK_WIDGET(view));

  // Show the window when Flutter renders.
  // Requires the view to be realized so we can start rendering.
  g_signal_connect_swapped(view, "first-frame", G_CALLBACK(first_frame_cb),
                           self);
  gtk_widget_realize(GTK_WIDGET(view));

  fl_register_plugins(FL_PLUGIN_REGISTRY(view));

  g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
  self->desktop_channel = fl_method_channel_new(
      fl_engine_get_binary_messenger(fl_view_get_engine(view)),
      "micago/linux_desktop", FL_METHOD_CODEC(codec));
  fl_method_channel_set_method_call_handler(self->desktop_channel,
                                            desktop_method_call, self, nullptr);

  gtk_widget_grab_focus(GTK_WIDGET(view));
}

// A second view shares the main engine, so preferences and contacts update
// live.
static void open_settings_window(MyApplication* self, const gchar* title) {
  if (self->settings_window != nullptr) {
    gtk_window_deiconify(self->settings_window);
    gtk_window_present(self->settings_window);
    return;
  }
  GtkWindow* window =
      GTK_WINDOW(gtk_application_window_new(GTK_APPLICATION(self)));
  self->settings_window = window;
  g_signal_connect(window, "destroy", G_CALLBACK(settings_window_destroyed),
                   self);
  configure_window(window, title, 960, 700);

  FlView* main_view = FL_VIEW(gtk_bin_get_child(GTK_BIN(self->main_window)));
  FlView* view = fl_view_new_for_engine(fl_view_get_engine(main_view));
  gtk_widget_show(GTK_WIDGET(view));
  gtk_container_add(GTK_CONTAINER(window), GTK_WIDGET(view));
  g_signal_connect_swapped(view, "first-frame", G_CALLBACK(first_frame_cb),
                           self);
  gtk_widget_realize(GTK_WIDGET(view));
  gtk_widget_grab_focus(GTK_WIDGET(view));
}

static int64_t open_media_window(MyApplication* self, const gchar* title) {
  if (self->media_window != nullptr) {
    set_window_title(self->media_window, title);
    gtk_widget_show(GTK_WIDGET(self->media_window));
    gtk_window_deiconify(self->media_window);
    gtk_window_present(self->media_window);
    GtkWidget* child = gtk_bin_get_child(GTK_BIN(self->media_window));
    if (FL_IS_VIEW(child)) {
      gtk_widget_grab_focus(child);
      return fl_view_get_id(FL_VIEW(child));
    }
    return -1;
  }
  GtkWindow* window =
      GTK_WINDOW(gtk_application_window_new(GTK_APPLICATION(self)));
  self->media_window = window;
  g_signal_connect(window, "destroy", G_CALLBACK(media_window_destroyed), self);
  configure_window(window, title, 1040, 760);

  FlView* main_view = FL_VIEW(gtk_bin_get_child(GTK_BIN(self->main_window)));
  FlView* view = fl_view_new_for_engine(fl_view_get_engine(main_view));
  GdkRGBA background_color;
  gdk_rgba_parse(&background_color, "#000000");
  fl_view_set_background_color(view, &background_color);
  gtk_widget_show(GTK_WIDGET(view));
  gtk_container_add(GTK_CONTAINER(window), GTK_WIDGET(view));
  g_signal_connect_swapped(view, "first-frame", G_CALLBACK(first_frame_cb),
                           self);
  gtk_widget_realize(GTK_WIDGET(view));
  gtk_widget_grab_focus(GTK_WIDGET(view));
  return fl_view_get_id(view);
}

// Implements GApplication::local_command_line.
static gboolean my_application_local_command_line(GApplication* application,
                                                  gchar*** arguments,
                                                  int* exit_status) {
  MyApplication* self = MY_APPLICATION(application);
  // Strip out the first argument as it is the binary name.
  self->dart_entrypoint_arguments = g_strdupv(*arguments + 1);

  g_autoptr(GError) error = nullptr;
  if (!g_application_register(application, nullptr, &error)) {
    g_warning("Failed to register: %s", error->message);
    *exit_status = 1;
    return TRUE;
  }

  g_application_activate(application);
  *exit_status = 0;

  return TRUE;
}

// Implements GApplication::startup.
static void my_application_startup(GApplication* application) {
  // MyApplication* self = MY_APPLICATION(object);

  // Perform any actions required at application startup.

  G_APPLICATION_CLASS(my_application_parent_class)->startup(application);
  g_autoptr(GSimpleAction) quit = g_simple_action_new("quit", nullptr);
  g_signal_connect(quit, "activate", G_CALLBACK(quit_action), application);
  g_action_map_add_action(G_ACTION_MAP(application), G_ACTION(quit));
  const gchar* quit_keys[] = {"<Primary>q", nullptr};
  gtk_application_set_accels_for_action(GTK_APPLICATION(application),
                                        "app.quit", quit_keys);
}

// Implements GApplication::shutdown.
static void my_application_shutdown(GApplication* application) {
  MyApplication* self = MY_APPLICATION(application);
  save_window_state(self);
  G_APPLICATION_CLASS(my_application_parent_class)->shutdown(application);
}

// Implements GObject::dispose.
static void my_application_dispose(GObject* object) {
  MyApplication* self = MY_APPLICATION(object);
  cancel_main_timers(self);
  g_clear_pointer(&self->dart_entrypoint_arguments, g_strfreev);
  g_clear_object(&self->desktop_channel);
  if (self->tray != nullptr) {
    app_indicator_set_status(self->tray, APP_INDICATOR_STATUS_PASSIVE);
    g_clear_object(&self->tray);
  }
  G_OBJECT_CLASS(my_application_parent_class)->dispose(object);
}

static void my_application_class_init(MyApplicationClass* klass) {
  G_APPLICATION_CLASS(klass)->activate = my_application_activate;
  G_APPLICATION_CLASS(klass)->local_command_line =
      my_application_local_command_line;
  G_APPLICATION_CLASS(klass)->startup = my_application_startup;
  G_APPLICATION_CLASS(klass)->shutdown = my_application_shutdown;
  G_OBJECT_CLASS(klass)->dispose = my_application_dispose;
}

static void my_application_init(MyApplication* self) {}

MyApplication* my_application_new() {
  // Set the program name to the application ID, which helps various systems
  // like GTK and desktop environments map this running application to its
  // corresponding .desktop file. This ensures better integration by allowing
  // the application to be recognized beyond its binary name.
  g_set_prgname(APPLICATION_ID);
  g_set_application_name("micaGO");
  gtk_window_set_default_icon_name(APPLICATION_ID);

  return MY_APPLICATION(g_object_new(
      my_application_get_type(), "application-id", APPLICATION_ID, nullptr));
}
