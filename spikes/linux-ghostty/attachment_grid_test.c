#include "attachment_grid.h"

static void owner_event(AttachmentGrids *grids, ZtSizeOwner owner) {
    const ZtAttachmentEvent event = {.kind = ZT_ATTACHMENT_SIZE_OWNER, .owner.kind = owner};
    g_assert_false(attachment_grid_event(grids, &event));
    g_assert_cmpint(grids->owner, ==, owner);
}

static void size_event(AttachmentGrids *grids, AttachmentGrid size) {
    const ZtAttachmentEvent event = {.kind = ZT_ATTACHMENT_SIZE, .size = {size.columns, size.rows}};
    g_assert_true(attachment_grid_event(grids, &event));
    g_assert_false(attachment_grid_event(grids, &event));
}

static void follows_server_grid_through_owner_handoff(void) {
    const AttachmentGrid mac = {100, 33};
    const AttachmentGrid gtk = {64, 20};
    const AttachmentGrid wider = {73, 21};
    AttachmentGrids grids = {0};
    g_assert_true(set_viewer_fit(&grids, gtk));
    g_assert_false(grid_can_feed(&grids));

    owner_event(&grids, ZT_OWNER_MACHINE);
    size_event(&grids, mac);
    grids.requested = grids.confirmed = (SurfaceGrid){mac, 16, 32};
    g_assert_true(grid_can_feed(&grids));
    g_assert_false(set_viewer_fit(&grids, gtk));

    g_assert_true(set_viewer_fit(&grids, wider));
    g_assert_true(grid_can_feed(&grids));
    owner_event(&grids, ZT_OWNER_UNKNOWN_MACHINE);
    owner_event(&grids, ZT_OWNER_NOBODY);
    owner_event(&grids, ZT_OWNER_THIS_VIEWER);
    g_assert_true(grid_can_feed(&grids));
    size_event(&grids, wider);
    g_assert_false(grid_can_feed(&grids));
    g_assert_true(grids_equal(grids.fit, wider));
    grids.requested = grids.confirmed = (SurfaceGrid){wider, 16, 32};
    g_assert_true(grid_can_feed(&grids));

    owner_event(&grids, ZT_OWNER_MACHINE);
    size_event(&grids, mac);
    g_assert_false(grid_can_feed(&grids));
    g_assert_false(set_viewer_fit(&grids, wider));
}

static void stale_resize_cannot_release_output_or_change_fit(void) {
    const SurfaceGrid local = {{64, 20}, 16, 32};
    const SurfaceGrid forced = {{100, 33}, 16, 32};
    AttachmentGrids grids = {.fit = local.grid};
    size_event(&grids, forced.grid);
    grids.requested = forced;
    grids.confirmed = local;
    g_assert_true(resize_pending(&grids));
    g_assert_false(grid_can_feed(&grids));
    grids.confirmed = (SurfaceGrid){forced.grid, 8, 16};
    g_assert_false(grid_can_feed(&grids));
    grids.confirmed = forced;
    g_assert_true(grid_can_feed(&grids));

    owner_event(&grids, ZT_OWNER_THIS_VIEWER);
    size_event(&grids, local.grid);
    grids.requested = local;
    grids.confirmed = forced;
    g_assert_false(grid_can_feed(&grids));
    g_assert_false(set_viewer_fit(&grids, local.grid));
    grids.confirmed = local;
    g_assert_true(grid_can_feed(&grids));
}

int main(int argc, char **argv) {
    g_test_init(&argc, &argv, NULL);
    g_test_set_nonfatal_assertions();
    g_test_add_func("/attachment_grid/owner_handoff", follows_server_grid_through_owner_handoff);
    g_test_add_func("/attachment_grid/stale_resize", stale_resize_cannot_release_output_or_change_fit);
    return g_test_run();
}
