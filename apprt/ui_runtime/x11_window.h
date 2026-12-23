#ifndef WITTY_UI_X11_WINDOW_H
#define WITTY_UI_X11_WINDOW_H

#include <math.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <X11/Xlib.h>
#include <X11/Xatom.h>
#include <X11/Xresource.h>
#include <X11/Xutil.h>
#include "sokol_app.h"

static inline void witty_ui_x11_identify(const char *class_name) {
    if (!class_name || !class_name[0]) return;
    Display *display = (Display *)sapp_x11_get_display();
    Window window = (Window)sapp_x11_get_window();
    if (!display || !window) return;

    XClassHint hint = { .res_name = "witty", .res_class = (char *)class_name };
    XSetClassHint(display, window, &hint);

    unsigned long pid = (unsigned long)getpid();
    Atom pid_prop = XInternAtom(display, "_NET_WM_PID", False);
    XChangeProperty(display, window, pid_prop, XA_CARDINAL, 32, PropModeReplace,
        (const unsigned char *)&pid, 1);

    Atom gtk_app_id = XInternAtom(display, "_GTK_APPLICATION_ID", False);
    Atom utf8_string = XInternAtom(display, "UTF8_STRING", False);
    if (gtk_app_id != None && utf8_string != None) {
        XChangeProperty(display, window, gtk_app_id, utf8_string, 8, PropModeReplace,
            (const unsigned char *)class_name, (int)strlen(class_name));
    }
    XFlush(display);
}

static inline bool witty_ui_x11_resize(unsigned int width, unsigned int height) {
    Display *display = (Display *)sapp_x11_get_display();
    Window window = (Window)sapp_x11_get_window();
    if (!display || !window) return false;
    XResizeWindow(display, window, width, height);
    XFlush(display);
    return true;
}

static inline double witty_ui_x11_scale(void) {
    double scale = (double)sapp_dpi_scale();
    if (!isfinite(scale) || scale <= 0.0) {
        scale = 0.0;
    }
    Display *display = (Display *)sapp_x11_get_display();
    if (display && scale == 0.0) {
        XrmInitialize();
        char *rms = XResourceManagerString(display);
        if (rms) {
            XrmDatabase db = XrmGetStringDatabase(rms);
            if (db) {
                char *type = NULL;
                XrmValue value;
                if (XrmGetResource(db, "Xft.dpi", "Xft.Dpi", &type, &value) &&
                    type && strcmp(type, "String") == 0 && value.addr) {
                    double dpi = atof(value.addr);
                    if (isfinite(dpi) && dpi > 0.0) {
                        scale = dpi / 96.0;
                    }
                }
                XrmDestroyDatabase(db);
            }
        }
    }
    if (scale <= 0.0 || scale == 1.0) {
        const char *gdk_scale = getenv("GDK_SCALE");
        if (gdk_scale && gdk_scale[0]) {
            double parsed = atof(gdk_scale);
            if (isfinite(parsed) && parsed > 0.0) {
                scale = parsed;
            }
        }
    }
    if (!isfinite(scale) || scale <= 0.0) {
        return 1.0;
    }
    if (scale < 0.5) return 0.5;
    if (scale > 8.0) return 8.0;
    return scale;
}

#endif
