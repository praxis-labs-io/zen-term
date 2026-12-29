use std::collections::BTreeMap;

use super::*;
use crate::panes::node::PaneRef;
use crate::panes::run::PaneRun;

const A: i64 = 1;
const B: i64 = 2;
const C: i64 = 3;
const D: i64 = 4;
const E: i64 = 5;
const NEW: i64 = 9;
const CANVAS: PaneRect = PaneRect {
    x: 0.0,
    y: 0.0,
    width: 6000.0,
    height: 3000.0,
};

fn leaf(id: i64) -> PaneNode {
    PaneNode::Leaf(id)
}

fn row(id: i64, ratio: f64, a: PaneNode, b: PaneNode) -> PaneNode {
    PaneNode::split(id, SplitAxis::Vertical, ratio, a, b)
}

fn column(id: i64, ratio: f64, a: PaneNode, b: PaneNode) -> PaneNode {
    PaneNode::split(id, SplitAxis::Horizontal, ratio, a, b)
}

fn example(row_weights: (f64, f64, f64), top: f64) -> PaneTree {
    let total = row_weights.0 + row_weights.1 + row_weights.2;
    PaneTree::new(
        row(
            1,
            row_weights.0 / total,
            leaf(A),
            row(
                2,
                row_weights.1 / (row_weights.1 + row_weights.2),
                leaf(B),
                column(3, top, leaf(C), leaf(D)),
            ),
        ),
        A,
    )
}

fn nested() -> PaneTree {
    PaneTree::new(
        row(
            1,
            1.0 / 3.0,
            leaf(A),
            row(
                2,
                0.5,
                column(3, 0.5, row(4, 0.5, leaf(B), leaf(C)), leaf(D)),
                leaf(E),
            ),
        ),
        A,
    )
}

fn cell(x: f64, y: f64, width: f64, height: f64) -> PaneRect {
    PaneRect::new(
        x * CANVAS.width,
        y * CANVAS.height,
        width * CANVAS.width,
        height * CANVAS.height,
    )
}

fn expect_frames(tree: Option<PaneTree>, expected: &[(i64, PaneRect)]) {
    let tree = tree.expect("operation changed nothing");
    let drawn = tree.root.frames(CANVAS, 0.0).expect("frames fit");
    assert_eq!(drawn.len(), expected.len());
    for &(id, want) in expected {
        let got = drawn.get(&id).copied().expect("pane missing");
        let deltas = [
            got.min_x() - want.min_x(),
            got.min_y() - want.min_y(),
            got.width - want.width,
            got.height - want.height,
        ];
        assert!(
            deltas.into_iter().all(|delta| delta.abs() <= 0.001),
            "pane {id} drew {got:?}, want {want:?}"
        );
    }
}

struct Generator {
    state: u64,
}

impl Generator {
    fn next(&mut self) -> f64 {
        self.state = self
            .state
            .wrapping_mul(6_364_136_223_846_793_005)
            .wrapping_add(1_442_695_040_888_963_407);
        ((self.state >> 11) as f64) / ((1_u64 << 53) as f64)
    }

    fn tree(&mut self, leaves: usize, next_leaf: &mut i64, next_split: &mut i64) -> PaneNode {
        if leaves <= 1 {
            *next_leaf += 1;
            return leaf(*next_leaf);
        }
        let in_a = 1 + (self.next() * ((leaves - 1) as f64)) as usize;
        *next_split += 1;
        let id = *next_split;
        let axis = if self.next() < 0.5 {
            SplitAxis::Vertical
        } else {
            SplitAxis::Horizontal
        };
        let ratio = 0.2 + 0.6 * self.next();
        let a = self.tree(in_a, next_leaf, next_split);
        let b = self.tree(leaves - in_a, next_leaf, next_split);
        PaneNode::split(id, axis, ratio, a, b)
    }
}

fn rebuilding_every_run(node: &PaneNode, next_split: &mut i64) -> PaneNode {
    let Some(mut run) = PaneRun::flatten(node) else {
        return node.clone();
    };
    run.map_nodes(|child| rebuilding_every_run(child, next_split));
    run.rebuilt(&mut || {
        *next_split += 1;
        *next_split
    })
}

fn worst_offset(
    first: Option<BTreeMap<i64, PaneRect>>,
    second: Option<BTreeMap<i64, PaneRect>>,
) -> f64 {
    let (Some(first), Some(second)) = (first, second) else {
        return f64::INFINITY;
    };
    let mut worst = 0.0_f64;
    for (id, frame) in first {
        let Some(&other) = second.get(&id) else {
            return f64::INFINITY;
        };
        worst = worst
            .max((frame.min_x() - other.min_x()).abs())
            .max((frame.min_y() - other.min_y()).abs())
            .max((frame.max_x() - other.max_x()).abs())
            .max((frame.max_y() - other.max_y()).abs());
    }
    worst
}

#[test]
fn pane_floor_rules() {
    let gap = 8.0;
    assert!(PaneFloor::has_room_to_split(
        488.0,
        160.0,
        SplitAxis::Vertical,
        gap
    ));
    assert!(!PaneFloor::has_room_to_split(
        487.0,
        160.0,
        SplitAxis::Vertical,
        gap
    ));
    assert!(!PaneFloor::has_room_to_split(
        488.0,
        159.0,
        SplitAxis::Vertical,
        gap
    ));
    assert!(PaneFloor::has_room_to_split(
        240.0,
        328.0,
        SplitAxis::Horizontal,
        gap
    ));
    assert!(!PaneFloor::has_room_to_split(
        240.0,
        327.0,
        SplitAxis::Horizontal,
        gap
    ));
    assert!(!PaneFloor::has_room_to_split(
        239.0,
        328.0,
        SplitAxis::Horizontal,
        gap
    ));

    assert_eq!(
        PaneFloor::best_fit_axis(1200.0, 800.0, gap),
        SplitAxis::Vertical
    );
    assert_eq!(
        PaneFloor::best_fit_axis(700.0, 800.0, gap),
        SplitAxis::Horizontal
    );
    assert_eq!(
        PaneFloor::best_fit_axis(800.0, 800.0, gap),
        SplitAxis::Vertical
    );
    assert_eq!(
        PaneFloor::best_fit_axis(480.0, 400.0, gap),
        SplitAxis::Horizontal
    );
    assert_eq!(
        PaneFloor::best_fit_axis(400.0, 300.0, gap),
        SplitAxis::Vertical
    );

    let stacked = column(2, 0.5, leaf(2), leaf(3));
    let root = row(1, 0.9, leaf(1), stacked.clone());
    assert_eq!(root.minimum_extent(SplitAxis::Vertical, gap), 488.0);
    assert_eq!(root.minimum_extent(SplitAxis::Horizontal, gap), 328.0);
    assert_eq!(stacked.minimum_extent(SplitAxis::Vertical, gap), 240.0);

    let col = column(1, 0.5, leaf(1), leaf(2));
    let rw = row(2, 0.5, leaf(1), leaf(2));
    let flipped = row(3, 0.5, leaf(2), leaf(1));
    assert!(rw.keeps_floors(
        PaneSize {
            width: 488.0,
            height: 328.0
        },
        gap,
        &col
    ));
    assert!(!rw.keeps_floors(
        PaneSize {
            width: 487.0,
            height: 328.0
        },
        gap,
        &col
    ));
    assert!(flipped.keeps_floors(
        PaneSize {
            width: 400.0,
            height: 328.0
        },
        gap,
        &rw
    ));
    assert!(!col.keeps_floors(
        PaneSize {
            width: 400.0,
            height: 300.0
        },
        gap,
        &rw
    ));
}

#[test]
fn pane_run_flatten_rebuild_and_insert() {
    let run = PaneRun::flatten(&example((5.0, 2.0, 3.0), 0.5).root).unwrap();
    assert_eq!(run.axis, SplitAxis::Vertical);
    let refs: Vec<PaneRef> = run.members.iter().map(|m| m.node.node_ref()).collect();
    assert_eq!(
        refs,
        vec![PaneRef::Leaf(A), PaneRef::Leaf(B), PaneRef::Split(3)]
    );
    for (member, want) in run.members.iter().zip([0.5, 0.2, 0.3]) {
        assert!((member.weight - want).abs() < 1e-9);
    }

    let leaning_left = row(
        1,
        0.7,
        row(2, 5.0 / 7.0, leaf(A), leaf(B)),
        column(3, 0.5, leaf(C), leaf(D)),
    );
    let left_run = PaneRun::flatten(&leaning_left).unwrap();
    let left_refs: Vec<PaneRef> = left_run.members.iter().map(|m| m.node.node_ref()).collect();
    assert_eq!(
        left_refs,
        vec![PaneRef::Leaf(A), PaneRef::Leaf(B), PaneRef::Split(3)]
    );
    for (member, want) in left_run.members.iter().zip([0.5, 0.2, 0.3]) {
        assert!((member.weight - want).abs() < 1e-9);
    }

    let huge = PaneRect::new(0.0, 0.0, 1e8, 1e8);
    let mut generator = Generator { state: 1429 };
    let mut mint = 100;
    for round in 0..300 {
        let mut next_leaf = 0;
        let mut next_split = 0;
        let tree = generator.tree(2 + round % 6, &mut next_leaf, &mut next_split);
        let rebuilt = rebuilding_every_run(&tree, &mut mint);
        assert_eq!(rebuilt.leaf_ids(), tree.leaf_ids());
        assert!(worst_offset(tree.frames(huge, 0.0), rebuilt.frames(huge, 0.0)) < 0.01);
    }

    let rebuilt = rebuilding_every_run(&example((1.0, 1.0, 1.0), 0.5).root, &mut mint);
    for split in [1, 2, 3] {
        assert!(rebuilt.path_to(PaneRef::Split(split)).is_empty());
    }

    let gap = 8.0;
    let leaning_right = row(
        1,
        0.4,
        leaf(A),
        row(2, 0.3, leaf(B), row(3, 0.6, leaf(C), leaf(D))),
    );
    let leaning_left = row(
        1,
        0.7,
        row(2, 0.6, row(3, 0.4, leaf(A), leaf(B)), leaf(C)),
        leaf(D),
    );
    let right_offset = worst_offset(
        leaning_right.frames(CANVAS, gap),
        rebuilding_every_run(&leaning_right, &mut mint).frames(CANVAS, gap),
    );
    let left_offset = worst_offset(
        leaning_left.frames(CANVAS, gap),
        rebuilding_every_run(&leaning_left, &mut mint).frames(CANVAS, gap),
    );
    assert!(right_offset < 0.001);
    assert!(left_offset > 0.001);
    assert!(left_offset <= 3.0 * gap / 2.0);

    for index in 0..=3 {
        let mut inserted = PaneRun::flatten(&example((5.0, 2.0, 3.0), 0.5).root).unwrap();
        inserted.insert(leaf(NEW), index);
        assert_eq!(inserted.members.len(), 4);
        assert_eq!(inserted.members[index].node.node_ref(), PaneRef::Leaf(NEW));
        assert!((inserted.members[index].weight - 0.25).abs() < 1e-9);
        inserted.members.remove(index);
        for (member, was) in inserted.members.iter().zip([0.5, 0.2, 0.3]) {
            assert!((member.weight - was * 0.75).abs() < 1e-9);
        }
    }

    let mut pair = PaneRun::flatten(&row(1, 0.25, leaf(A), leaf(B))).unwrap();
    pair.insert(leaf(NEW), 2);
    for (member, want) in pair.members.iter().zip([1.0 / 6.0, 0.5, 1.0 / 3.0]) {
        assert!((member.weight - want).abs() < 1e-9);
    }
}

#[test]
fn frames_respect_gap_and_floors() {
    let frames = example((1.0, 1.0, 1.0), 0.5)
        .root
        .frames(PaneRect::new(10.0, 20.0, 3008.0, 1208.0), 8.0)
        .unwrap();
    assert_eq!(
        frames[&A],
        PaneRect::new(10.0, 20.0, 3008.0 / 3.0 - 4.0, 1208.0)
    );
    assert_eq!(frames[&C].min_y(), 20.0);
    assert_eq!(frames[&C].height, 600.0);
    assert_eq!(frames[&D].min_y(), 628.0);
    assert_eq!(frames[&D].max_y(), 1228.0);
    assert_eq!(frames[&D].max_x(), 3018.0);

    let narrow = row(1, 0.1, leaf(A), leaf(B));
    let narrow_frames = narrow
        .frames(PaneRect::new(0.0, 0.0, 1000.0, 600.0), 8.0)
        .unwrap();
    assert_eq!(narrow_frames[&A].width, PaneFloor::WIDTH);
    assert_eq!(narrow_frames[&B].min_x(), PaneFloor::WIDTH + 8.0);

    let tree = example((1.0, 1.0, 1.0), 0.5).root;
    assert!(
        tree.frames(PaneRect::new(0.0, 0.0, 736.0, 328.0), 8.0)
            .is_some()
    );
    assert!(
        tree.frames(PaneRect::new(0.0, 0.0, 735.0, 328.0), 8.0)
            .is_none()
    );
    assert!(
        tree.frames(PaneRect::new(0.0, 0.0, 736.0, 327.0), 8.0)
            .is_none()
    );
}

#[test]
fn divider_move_pushes_floored_panes_and_isolates_overfull_rows() {
    let gap = 8.0;
    let pair_right = PaneTree::new(row(1, 0.5, leaf(1), row(2, 0.5, leaf(2), leaf(3))), 1);
    let drawn = |extent: f64| move |id: i64| if id == 1 { Some(extent) } else { None };

    let moved = pair_right
        .moving_divider(2, 0.5 - 100.0 / 488.0, gap, drawn(900.0))
        .unwrap();
    let inner = moved.shown_split(2, gap, drawn(900.0)).unwrap();
    assert!((inner.extent - 588.0).abs() < 1e-9);
    assert!((inner.ratio * inner.extent - gap / 2.0 - 240.0).abs() < 1e-9);

    let pushed = pair_right
        .moving_divider(2, -5.0, gap, drawn(900.0))
        .unwrap();
    let outer = pushed.shown_split(1, gap, drawn(900.0)).unwrap();
    assert!((outer.ratio * outer.extent - gap / 2.0 - 240.0).abs() < 1e-9);
    assert!(pushed.moving_divider(2, -5.0, gap, drawn(900.0)).is_none());

    let stack = column(4, 0.5, row(2, 0.5, leaf(2), leaf(3)), leaf(4));
    let nested_stack = PaneTree::new(row(1, 0.5, leaf(1), row(3, 0.6, stack, leaf(5))), 1);
    let before_far = nested_stack.shown_split(3, gap, drawn(2000.0)).unwrap();
    let before_far_pos = 2000.0 - before_far.extent * (1.0 - before_far.ratio);
    let after = nested_stack
        .moving_divider(2, 0.1, gap, drawn(2000.0))
        .unwrap();
    let after_far = after.shown_split(3, gap, drawn(2000.0)).unwrap();
    let after_far_pos = 2000.0 - after_far.extent * (1.0 - after_far.ratio);
    assert!((after_far_pos - before_far_pos).abs() < 1e-9);

    let overfull = row(
        5,
        0.5,
        row(6, 0.5, leaf(1), leaf(2)),
        row(7, 0.5, leaf(3), leaf(4)),
    );
    let free_pair = row(2, 0.5, leaf(5), leaf(6));
    let stacked = PaneTree::new(column(4, 0.5, overfull, free_pair), 1);
    let adjusted = stacked
        .moving_divider(2, 0.4, gap, |_| Some(900.0))
        .unwrap();
    assert!((adjusted.ratio(2).unwrap() - 0.4).abs() < 1e-9);

    assert!(pair_right.shown_split(2, gap, drawn(735.0)).is_none());
    assert!(pair_right.shown_split(2, gap, drawn(736.0)).is_some());
    assert!(
        pair_right
            .moving_divider(9, 0.4, gap, drawn(2000.0))
            .is_none()
    );
}

#[test]
fn tree_ops_split_close_and_queries() {
    let tree = PaneTree::single_leaf(1)
        .splitting(1, SplitAxis::Vertical, 2, 1, false)
        .splitting(2, SplitAxis::Vertical, 3, 2, false)
        .splitting(3, SplitAxis::Horizontal, 4, 3, false);
    assert_eq!(tree.leaf_ids(), vec![1, 2, 3, 4]);
    assert_eq!(tree.focused_leaf, 4);

    assert_eq!(
        tree.enclosing_split(1, SplitAxis::Vertical),
        Some(EnclosingSplit {
            split: 1,
            on_side_a: true
        })
    );
    assert_eq!(
        tree.enclosing_split(4, SplitAxis::Vertical),
        Some(EnclosingSplit {
            split: 2,
            on_side_a: false
        })
    );
    assert_eq!(
        tree.enclosing_split(4, SplitAxis::Horizontal),
        Some(EnclosingSplit {
            split: 3,
            on_side_a: false
        })
    );
    assert_eq!(tree.enclosing_split(1, SplitAxis::Horizontal), None);
    assert_eq!(tree.edge_split_id(2, SplitAxis::Vertical, true), Some(2));
    assert_eq!(tree.ratio(2), Some(0.5));
    assert_eq!(tree.ratio(99), None);

    let closed = tree.closing(4).unwrap();
    assert_eq!(closed.leaf_ids(), vec![1, 2, 3]);
    assert_eq!(closed.focused_leaf, 3);
    assert!(PaneTree::single_leaf(1).closing(1).is_none());
}

#[test]
fn moving_placing_arranging_and_dropping() {
    let mut next_split = 100;
    let mut mint = || {
        next_split += 1;
        next_split
    };
    let third = 1.0 / 3.0;

    let tree = example((1.0, 1.0, 1.0), 0.5);
    let frames = tree.root.frames(CANVAS, 0.0).unwrap();
    expect_frames(
        tree.moving(B, Direction::Right, &frames, &mut mint),
        &[
            (A, cell(0.0, 0.0, third, 1.0)),
            (C, cell(third, 0.0, 2.0 * third, third)),
            (B, cell(third, third, 2.0 * third, third)),
            (D, cell(third, 2.0 * third, 2.0 * third, third)),
        ],
    );
    assert!(
        tree.moving(A, Direction::Left, &frames, &mut mint)
            .is_none()
    );

    expect_frames(
        nested().placing(NEW, PaneSlot::Divider { split: 3 }, &mut mint),
        &[
            (A, cell(0.0, 0.0, third, 1.0)),
            (B, cell(third, 0.0, third / 2.0, third)),
            (C, cell(0.5, 0.0, third / 2.0, third)),
            (NEW, cell(third, third, third, third)),
            (D, cell(third, 2.0 * third, third, third)),
            (E, cell(2.0 * third, 0.0, third, 1.0)),
        ],
    );
    assert_eq!(tree.divider_between(B, C, None), Some(2));
    assert_eq!(tree.divider_between(A, C, None), None);
    let swapped = tree.swapping(A, D).unwrap();
    assert_eq!(swapped.leaf_ids(), vec![D, B, C, A]);

    let uneven = example((5.0, 2.0, 3.0), 0.2);
    expect_frames(
        uneven.flipping_run(SplitAxis::Vertical, C, &mut mint),
        &[
            (C, cell(0.0, 0.0, 0.3, 0.2)),
            (D, cell(0.0, 0.2, 0.3, 0.8)),
            (B, cell(0.3, 0.0, 0.2, 1.0)),
            (A, cell(0.5, 0.0, 0.5, 1.0)),
        ],
    );
    expect_frames(
        uneven.equalizing_all_runs(&mut mint),
        &[
            (A, cell(0.0, 0.0, third, 1.0)),
            (B, cell(third, 0.0, third, 1.0)),
            (C, cell(2.0 * third, 0.0, third, 0.5)),
            (D, cell(2.0 * third, 0.5, third, 0.5)),
        ],
    );

    assert_eq!(
        tree.slot(
            PanePoint { x: 10.0, y: 1500.0 },
            None,
            false,
            &frames,
            CANVAS,
            20.0
        ),
        Some(PaneSlot::RootEdge {
            side: Direction::Left
        })
    );
    assert_eq!(
        tree.slot(
            PanePoint {
                x: 2010.0,
                y: 1500.0
            },
            None,
            false,
            &frames,
            CANVAS,
            20.0
        ),
        Some(PaneSlot::Divider { split: 1 })
    );
    assert_eq!(
        tree.slot(
            PanePoint {
                x: 1000.0,
                y: 1500.0
            },
            Some(B),
            false,
            &frames,
            CANVAS,
            20.0
        ),
        Some(PaneSlot::Swap { with: A })
    );
    assert_eq!(
        tree.slot(
            PanePoint {
                x: 1000.0,
                y: 1500.0
            },
            None,
            false,
            &frames,
            CANVAS,
            20.0
        ),
        Some(PaneSlot::Edge {
            pane: A,
            side: Direction::Down
        })
    );

    let pair = PaneTree::new(row(1, 0.5, leaf(A), leaf(B)), A);
    let narrow = PaneRect::new(0.0, 0.0, 700.0, 300.0);
    assert_eq!(
        pair.drop(
            NEW,
            PaneSlot::RootEdge {
                side: Direction::Left
            },
            narrow,
            8.0
        ),
        Some(PaneDrop::Refused)
    );
    assert_eq!(
        pair.drop(B, PaneSlot::Divider { split: 1 }, CANVAS, 8.0),
        None
    );
    assert_eq!(
        tree.drop(A, PaneSlot::Swap { with: D }, CANVAS, 0.0),
        Some(PaneDrop::Lands { frame: frames[&D] })
    );
}

#[test]
fn spatial_nav_and_diff() {
    let mut frames = BTreeMap::new();
    frames.insert(1, PaneRect::new(0.0, 0.0, 700.0, 700.0));
    frames.insert(2, PaneRect::new(0.0, 710.0, 700.0, 290.0));
    frames.insert(3, PaneRect::new(710.0, 0.0, 290.0, 1000.0));
    assert_eq!(nearest_leaf(3, &frames, Direction::Down), None);
    assert_eq!(nearest_leaf(3, &frames, Direction::Left), Some(1));
    assert_eq!(nearest_leaf(2, &frames, Direction::Up), Some(1));
    assert!(!lies_in_direction(3, Direction::Up, 2, &frames));
    assert!(lies_in_direction(1, Direction::Up, 2, &frames));

    let diff = pane_diff(vec![3, 1, 2], vec![2, 1, 4]);
    assert_eq!(
        diff,
        PaneDiff {
            created: vec![4],
            removed: vec![3],
            retained: vec![2, 1],
        }
    );
}

#[test]
fn flat_round_trip_and_sentinel_disjointness() {
    let tree = PaneTree::new(row(-1, 0.5, leaf(A), row(-2, 0.5, leaf(B), leaf(C))), A);
    let flat = tree.to_flat();
    assert_eq!(PaneTree::from_flat(&flat), Some(tree.clone()));
    assert_eq!(PaneNode::from_flat(&[]), None);

    let result = pane_tree_placing(flat, NEW, PaneSlot::RootEnd).unwrap();
    assert!(!result.minted_split_ids.is_empty());
    for sentinel in &result.minted_split_ids {
        assert!(*sentinel != -1 && *sentinel != -2);
    }
    let decoded = PaneTree::from_flat(&result.tree).unwrap();
    assert_eq!(decoded.leaf_ids(), vec![A, B, C, NEW]);
}

#[test]
fn signed_rect_dimensions_standardize_in_frames_and_slot() {
    let pair = PaneTree::new(row(1, 0.5, leaf(A), leaf(B)), A);
    let flipped = PaneRect::new(1000.0, 600.0, -1000.0, -600.0);
    let frames = pair.root.frames(flipped, 8.0).unwrap();
    assert_eq!(frames[&A], PaneRect::new(0.0, 0.0, 496.0, 600.0));
    assert_eq!(frames[&B], PaneRect::new(504.0, 0.0, 496.0, 600.0));

    let mut signed_frames = BTreeMap::new();
    signed_frames.insert(A, PaneRect::new(496.0, 600.0, -496.0, -600.0));
    signed_frames.insert(B, PaneRect::new(1000.0, 600.0, -496.0, -600.0));
    assert_eq!(
        pair.slot(
            PanePoint { x: 100.0, y: 300.0 },
            None,
            false,
            &signed_frames,
            flipped,
            20.0
        ),
        Some(PaneSlot::Edge {
            pane: A,
            side: Direction::Left
        })
    );
}
