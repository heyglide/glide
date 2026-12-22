#pragma once
#include <stdint.h>

typedef void (*glide_event_fn)(const char *json, void *ctx);
/* Returns a malloc'd JSON string: {data,w,h,x,y,width,height,sx,sy,hash,ui} or {error}. Rust frees it.
   full != 0 captures the whole display instead of the active window. */
typedef char *(*glide_capture_fn)(void *ctx, int full);

void glide_init(const char *data_dir, glide_event_fn event, glide_capture_fn capture, void *ctx);
/* JSON request in, JSON reply out. Free the reply with glide_free. May block on network. */
char *glide_call(const char *request);
void glide_free(char *s);
