// Waybar CFFI module. Keep one GTK button per workspace across focus changes.
#include "waybar_cffi_module.h"
#include <gio/gunixinputstream.h>

const size_t wbcffi_version = 2;

typedef struct {
    GtkWidget *box;
    GHashTable *buttons;
    GSubprocess *worker;
    guint watch;
    int active;
} Spaces;

static void focus(GtkButton *button, gpointer id) {
    g_autofree char *cmd = g_strdup_printf(
        "hyprctl dispatch 'hl.dsp.focus({workspace = %d})'", GPOINTER_TO_INT(id));
    g_spawn_command_line_async(cmd, NULL);
}

static void highlight(GtkWidget *button, gboolean active) {
    if (!button) return;
    GtkStyleContext *style = gtk_widget_get_style_context(button);
    if (active) gtk_style_context_add_class(style, "active");
    else gtk_style_context_remove_class(style, "active");
}

// The helper sends "focus ID", "remove ID", or "set ID POSITION SVG".
static void apply(Spaces *s, char *line) {
    g_auto(GStrv) fields = g_strsplit(line, " ", 4);
    if (!fields[0] || !fields[1]) return;
    int id = (int)g_ascii_strtoll(fields[1], NULL, 10);
    gpointer key = GINT_TO_POINTER(id);
    GtkWidget *button = g_hash_table_lookup(s->buttons, key);
    if (g_str_equal(fields[0], "focus")) {
        if (id == s->active) return;
        highlight(g_hash_table_lookup(s->buttons, GINT_TO_POINTER(s->active)), FALSE);
        s->active = id;
        highlight(button, TRUE);
    } else if (g_str_equal(fields[0], "remove")) {
        if (button) gtk_widget_destroy(button);
        g_hash_table_remove(s->buttons, key);
    } else if (g_str_equal(fields[0], "set") && fields[2] && fields[3]) {
        g_autoptr(GInputStream) stream = g_memory_input_stream_new_from_data(fields[3], -1, NULL);
        g_autoptr(GdkPixbuf) svg = gdk_pixbuf_new_from_stream(stream, NULL, NULL);
        if (!svg) return;
        if (!button) {
            button = gtk_button_new();
            gtk_container_add(GTK_CONTAINER(button), gtk_image_new());
            gtk_box_pack_start(GTK_BOX(s->box), button, FALSE, FALSE, 0);
            gtk_box_reorder_child(GTK_BOX(s->box), button, (int)g_ascii_strtoll(fields[2], NULL, 10));
            g_signal_connect(button, "clicked", G_CALLBACK(focus), key);
            g_hash_table_insert(s->buttons, key, button);
            highlight(button, id == s->active);
        }
        gtk_image_set_from_pixbuf(GTK_IMAGE(gtk_bin_get_child(GTK_BIN(button))), svg);
        gtk_widget_show_all(button);
    }
}

static gboolean receive(GIOChannel *pipe, GIOCondition condition, gpointer data) {
    Spaces *s = data;
    for (;;) {
        g_autofree char *line = NULL;
        GIOStatus status = g_io_channel_read_line(pipe, &line, NULL, NULL, NULL);
        if (status == G_IO_STATUS_AGAIN && !(condition & (G_IO_HUP | G_IO_ERR))) return G_SOURCE_CONTINUE;
        if (status != G_IO_STATUS_NORMAL) {
            s->watch = 0;
            return G_SOURCE_REMOVE;
        }
        apply(s, g_strchomp(line));
    }
}

void *wbcffi_init(const wbcffi_init_info *info, const wbcffi_config_entry *config, size_t len) {
    GSubprocess *worker = g_subprocess_new(G_SUBPROCESS_FLAGS_STDOUT_PIPE, NULL, "waybar-spaces", NULL);
    if (!worker) return NULL;
    Spaces *s = g_new0(Spaces, 1);
    s->worker = worker;
    s->buttons = g_hash_table_new(g_direct_hash, g_direct_equal);
    s->box = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 0);
    gtk_widget_set_name(s->box, "spaces");
    gtk_container_add(info->get_root_widget(info->obj), s->box);
    gtk_widget_show(s->box);
    GInputStream *out = g_subprocess_get_stdout_pipe(worker);
    GIOChannel *pipe = g_io_channel_unix_new(g_unix_input_stream_get_fd(G_UNIX_INPUT_STREAM(out)));
    g_io_channel_set_flags(pipe, G_IO_FLAG_NONBLOCK, NULL);
    s->watch = g_io_add_watch(pipe, G_IO_IN | G_IO_HUP | G_IO_ERR, receive, s);
    g_io_channel_unref(pipe);
    return s;
}

void wbcffi_deinit(void *instance) {
    Spaces *s = instance;
    if (s->watch) g_source_remove(s->watch);
    g_subprocess_force_exit(s->worker);
    g_object_unref(s->worker);
    g_hash_table_unref(s->buttons);
    g_free(s);
}
