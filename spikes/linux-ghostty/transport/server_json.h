#ifndef ZT_SERVER_JSON_H
#define ZT_SERVER_JSON_H

#include "attachment.h"

GBytes *zt_server_hello(void);
GBytes *zt_server_attach(const ZtAttachmentOptions *options);
char *zt_server_display(const ZtViewerDisplay *display);
bool zt_server_reply(const void *bytes, size_t length, bool hello, uint32_t *channel,
                     ZtAttachmentEvent *stop);
bool zt_server_owner(const void *bytes, size_t length, ZtAttachmentEvent *event);
void zt_server_ending(const void *bytes, size_t length, ZtAttachmentEvent *stop);

#endif
