#ifndef LINUX_GHOSTTY_ATTACHMENT_GRID_H
#define LINUX_GHOSTTY_ATTACHMENT_GRID_H

#include "attachment.h"

typedef struct {
    uint16_t columns, rows;
} AttachmentGrid;

typedef struct {
    AttachmentGrid grid;
    uint32_t cell_width, cell_height;
} SurfaceGrid;

typedef struct {
    AttachmentGrid fit, terminal;
    SurfaceGrid requested, confirmed;
    ZtSizeOwner owner;
} AttachmentGrids;

static inline bool grid_valid(AttachmentGrid grid) {
    return grid.columns && grid.rows;
}

static inline bool grids_equal(AttachmentGrid a, AttachmentGrid b) {
    return a.columns == b.columns && a.rows == b.rows;
}

static inline bool set_viewer_fit(AttachmentGrids *grids, AttachmentGrid fit) {
    const bool resized = !grids_equal(grids->fit, fit);
    grids->fit = fit;
    return resized;
}

static inline bool attachment_grid_event(AttachmentGrids *grids, const ZtAttachmentEvent *event) {
    if (event->kind == ZT_ATTACHMENT_SIZE_OWNER) grids->owner = event->owner.kind;
    if (event->kind != ZT_ATTACHMENT_SIZE) return false;
    const AttachmentGrid terminal = {event->size.columns, event->size.rows};
    const bool resized = !grids_equal(grids->terminal, terminal);
    grids->terminal = terminal;
    return resized;
}

static inline bool surface_grids_equal(SurfaceGrid a, SurfaceGrid b) {
    return grids_equal(a.grid, b.grid) && a.cell_width == b.cell_width && a.cell_height == b.cell_height;
}

static inline bool resize_pending(const AttachmentGrids *grids) {
    return grid_valid(grids->requested.grid) && !surface_grids_equal(grids->requested, grids->confirmed);
}

// Even after an owner change, the stream uses the previous grid until its ordered SIZE frame.
static inline bool grid_can_feed(const AttachmentGrids *grids) {
    return grid_valid(grids->terminal) && grids_equal(grids->terminal, grids->requested.grid) && !resize_pending(grids);
}

#endif
