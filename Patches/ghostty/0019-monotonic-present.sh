#!/bin/bash

set -euo pipefail

SOURCE_DIR="${1:?Usage: $0 <ghostty-source-dir>}"

# =============================================================================
# Never put a frame on screen that is older than the one already there
# =============================================================================
#
# On macOS the terminal briefly showed a whole earlier frame and then caught
# up: typed text lost its last letter for a frame ("them → the → them"), a
# scrolling TUI jumped between two positions. Two things did it.
#
# 1. Presents out of order. A render-thread frame finishes in a Metal
#    completion handler, on a Metal thread, which hops to the main queue to
#    set the layer's contents. A synchronous draw (the layer's display
#    callback, ghostty_surface_draw) sets them on the main thread directly.
#    Nothing orders the two, so a frame the render thread finished just
#    before a main-thread draw can land on top of it; completion handlers on
#    different Metal threads race to the main queue the same way. A viewer
#    re-claiming the pane (a resize and a redraw each time) does this
#    several times a run. Every frame now takes a number when it begins,
#    under the draw mutex, so the numbers follow the terminal state the
#    frames drew. The layer keeps the number of the frame it shows and skips
#    a frame that is not newer. A frame discarded for the wrong size does
#    not count as shown. The number is a plain ivar on the layer: every
#    present runs on the main thread (the async path hops there, sync draws
#    come from it, the UIKit platforms present from it), and a block still
#    queued after the renderer is gone retains the layer, not the renderer.
#
# 2. Surfaces reused while the window server still holds them. The swap
#    chain hands a surface back as soon as the GPU is done with it. When the
#    window server still has it (it is on screen, or a composite of it is
#    pending), it can show the surface's earlier picture for a frame after
#    the renderer has drawn the next frame into it. Upstream's own code has
#    this; the busier the main thread, the more often. On macOS, a frame
#    whose surface IOSurfaceIsInUse reports held draws into a fresh one; the
#    old one lives on in the layer and goes when the window server lets go.
#    Measured on a Debug Mac app with its main thread kept busy, over six
#    40-second recordings each: unpatched 9 step-backs, (1) alone 13,
#    (1) and (2) 0, with a few percent of frames getting a fresh surface.
#
# Exact anchors only (Script/support/anchored_edit.py).
# =============================================================================

PYTHONPATH="$(cd "$(dirname "$0")/../../Script/support" && pwd)" python3 - "$SOURCE_DIR" <<'PY'
import sys

from anchored_edit import Source

source_dir = sys.argv[1]

# ── src/renderer/Metal.zig ───────────────────────────────────────────────────
src = Source(source_dir, "src/renderer/Metal.zig")
src.insert_after(
    "autorelease_pool: ?*objc.AutoreleasePool = null,\n",
    """
/// The number of the last frame begun. Frames begin under the renderer's
/// draw mutex, so a higher number always drew newer terminal state; the
/// layer uses it to refuse a frame older than the one it shows.
frame_seq: u64 = 0,
""",
)
src.replace(
    """pub inline fn present(self: *Metal, target: Target, sync: bool) !void {
    // iOS: always present synchronously — the render loop already runs on
    // the main thread, so the async GCD hop is unnecessary overhead.
    if (comptime (builtin.os.tag == .ios or builtin.os.tag == .visionos or builtin.os.tag == .maccatalyst)) {
        try self.layer.setSurface(target.surface);
        return;
    }
    if (sync) {
        self.layer.setSurfaceSync(target.surface);
    } else {
        try self.layer.setSurface(target.surface);
    }
}
""",
    """pub inline fn present(self: *Metal, target: Target, sync: bool, seq: u64) !void {
    // iOS: always present synchronously — the render loop already runs on
    // the main thread, so the async GCD hop is unnecessary overhead.
    if (comptime (builtin.os.tag == .ios or builtin.os.tag == .visionos or builtin.os.tag == .maccatalyst)) {
        try self.layer.setSurface(target.surface, seq);
        return;
    }
    if (sync) {
        self.layer.setSurfaceSync(target.surface, seq);
    } else {
        try self.layer.setSurface(target.surface, seq);
    }
}
""",
)
src.replace(
    "    return try Frame.begin(.{ .queue = self.queue }, renderer, target);\n",
    """    // `self` is `&renderer.api`; the count lives there.
    renderer.api.frame_seq += 1;

    // The GPU is done with this target, but the window server may still
    // hold its surface and show its earlier picture once we draw over it.
    // Draw into a fresh surface; the old one goes when it is let go.
    if (comptime builtin.os.tag == .macos) {
        if (macos.c.IOSurfaceIsInUse(@ptrCast(target.surface)) != 0) {
            const fresh = try self.initTarget(target.width, target.height);
            target.deinit();
            target.* = fresh;
        }
    }

    return try Frame.begin(.{
        .queue = self.queue,
        .seq = renderer.api.frame_seq,
    }, renderer, target);
""",
)
src.save()

# ── src/renderer/metal/Frame.zig ─────────────────────────────────────────────
src = Source(source_dir, "src/renderer/metal/Frame.zig")
src.replace(
    """    /// MTLCommandQueue
    queue: objc.Object,
};
""",
    """    /// MTLCommandQueue
    queue: objc.Object,

    /// This frame's number (Metal.frame_seq), handed to the present.
    seq: u64,
};
""",
)
src.replace(
    """            .target = target,
            .sync = false,
        },
""",
    """            .target = target,
            .sync = false,
            .seq = opts.seq,
        },
""",
)
src.replace(
    """    target: *Target,
    sync: bool,
}, .{
""",
    """    target: *Target,
    sync: bool,
    seq: u64,
}, .{
""",
)
src.replace(
    """            block.target.*,
            block.sync,
        ) catch |err| {
""",
    """            block.target.*,
            block.sync,
            block.seq,
        ) catch |err| {
""",
)
src.save()

# ── src/renderer/metal/IOSurfaceLayer.zig ────────────────────────────────────
src = Source(source_dir, "src/renderer/metal/IOSurfaceLayer.zig")
src.replace(
    "pub inline fn setSurface(self: *IOSurfaceLayer, surface: *IOSurface) !void {\n",
    "pub inline fn setSurface(self: *IOSurfaceLayer, surface: *IOSurface, seq: u64) !void {\n",
)
src.replace(
    """        .layer = self.layer.value,
        .surface = surface,
    }, &setSurfaceCallback);
""",
    """        .layer = self.layer.value,
        .surface = surface,
        .seq = seq,
    }, &setSurfaceCallback);
""",
)
src.replace(
    """pub inline fn setSurfaceSync(self: *IOSurfaceLayer, surface: *IOSurface) void {
    self.layer.setProperty("contents", surface);
}
""",
    """pub inline fn setSurfaceSync(self: *IOSurfaceLayer, surface: *IOSurface, seq: u64) void {
    if (!claimFrame(self.layer, seq)) return;
    self.layer.setProperty("contents", surface);
}

/// The ivar that holds the number of the frame on screen.
const shown_frame_ivar = "shown_frame";

/// Records `seq` as the frame on screen and returns true, or returns false
/// when the layer already shows that frame or a newer one. Main thread only
/// (see `setSurface`).
fn claimFrame(layer: objc.Object, seq: u64) bool {
    const ivar = objc.c.class_getInstanceVariable(
        objc.c.object_getClass(layer.value),
        shown_frame_ivar,
    );
    const offset: usize = @intCast(objc.c.ivar_getOffset(ivar));
    const shown: *u64 = @ptrFromInt(@intFromPtr(layer.value) + offset);
    if (seq <= shown.*) return false;
    shown.* = seq;
    return true;
}
""",
)
src.replace(
    """    layer: objc.c.id,
    surface: *IOSurface,
}, .{}, void);
""",
    """    layer: objc.c.id,
    surface: *IOSurface,
    seq: u64,
}, .{}, void);
""",
)
# After 0005's size check, which names this line as its marker: leave it be.
src.insert_after(
    "    if (dw > max_drift or dh > max_drift) return;\n",
    """
    // A frame older than the one on screen finished late; drop it.
    if (!claimFrame(layer, block.seq)) return;
""",
)
src.replace(
    """    if (!subclass.addIvar("display_ctx")) return error.ObjCFailed;
""",
    """    if (!subclass.addIvar("display_ctx")) return error.ObjCFailed;
    // A plain u64, not an object, so not `addIvar` (always `id`). The
    // runtime zero-fills it: no frame shown yet.
    const added = objc.c.class_addIvar(
        subclass.value,
        shown_frame_ivar,
        @sizeOf(u64),
        std.math.log2_int(usize, @alignOf(u64)),
        "Q",
    );
    // BOOL is `bool` on arm64 and `i8` on x86_64.
    const ok = switch (@TypeOf(added)) {
        bool => added,
        else => added != 0,
    };
    if (!ok) return error.ObjCFailed;
""",
)
src.save()
PY

echo "[+] monotonic present applied"
