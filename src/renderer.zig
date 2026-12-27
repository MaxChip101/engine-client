const std = @import("std");
const math = std.math;
const mem = std.mem;
const log = std.log;

const sdl = @import("sdl3");
const gl = @import("gl");
const zm = @import("zmath");

const Window = @import("windows.zig").Window;

/// [0  1   2  3]
/// [4  5   6  7]
/// [8  9  10 11]
/// [12 13 14 15]
pub const Mat4 = [16]f32;
/// {x, y, z}
pub const Vec3 = [3]f32;
/// {r, g, b, a}
pub const Rgba8 = [4]u8;
/// {r, g, b, a}
pub const RgbaF32 = [4]f32;

// helper functions for zmath
fn faceNormal(a: Vec3, b: Vec3, c: Vec3) zm.Vec {
    const pa = zm.loadArr3(a);
    return zm.cross3(zm.loadArr3(b) - pa, zm.loadArr3(c) - pa);
}

fn safeNormalize3(v: zm.Vec) zm.Vec {
    if (zm.lengthSq3(v)[0] < 1e-12) return .{ 0.0, 0.0, 1.0, 0.0 };
    return zm.normalize3(v);
}

fn logSdlError() void {
    log.err("[SDL] error: {s}", .{sdl.SDL_GetError()});
}

/// {x, y, width, height}
pub const Viewport = [4]i32;

pub const Vertex = extern struct {
    /// {x, y, z}
    pos: [3]f32,
    /// {u, v}
    uv: [2]f32 = .{ 0.0, 0.0 },
    /// {x, y, z}
    normal: [3]f32 = .{ 0.0, 0.0, 0.0 },
};

pub const Func = enum(u32) {
    Never = gl.NEVER,
    Less = gl.LESS,
    Equal = gl.EQUAL,
    LessEqual = gl.LEQUAL,
    Greater = gl.GREATER,
    NotEqual = gl.NOTEQUAL,
    GreaterEqual = gl.GEQUAL,
    Always = gl.ALWAYS,
};

const TextureWrap = enum(u32) {
    Repeat = gl.REPEAT,
    Clamp = gl.CLAMP_TO_EDGE,
    LitBorder = gl.CLAMP_TO_BORDER,
};

pub const TextureFormat = enum(u32) {
    R8 = gl.R8,
    Rg8 = gl.RG8,
    Rgba8 = gl.RGBA8,
    Srgb8Alpha8 = gl.SRGB8_ALPHA8,

    R16F = gl.R16F,
    Rg16F = gl.RG16F,
    Rgba16F = gl.RGBA16F,
    R32F = gl.R32F,
    Rgba32F = gl.RGBA32F,

    Depth16 = gl.DEPTH_COMPONENT16,
    Depth24 = gl.DEPTH_COMPONENT24,
    Depth32F = gl.DEPTH_COMPONENT32F,
    Depth24Stencil8 = gl.DEPTH24_STENCIL8,

    pub fn isDepth(self: TextureFormat) bool {
        return switch (self) {
            .Depth16, .Depth24, .Depth32F, .Depth24Stencil8 => true,
            else => false,
        };
    }

    pub fn glUploadFormat(self: TextureFormat) u32 {
        return switch (self) {
            .R8, .R16F, .R32F => gl.RED,
            .Rg8, .Rg16F => gl.RG,
            .Rgba8, .Srgb8Alpha8, .Rgba16F, .Rgba32F => gl.RGBA,
            .Depth16, .Depth24, .Depth32F => gl.DEPTH_COMPONENT,
            .Depth24Stencil8 => gl.DEPTH_STENCIL,
        };
    }

    pub fn glUploadType(self: TextureFormat) u32 {
        return switch (self) {
            .R8, .Rg8, .Rgba8, .Srgb8Alpha8 => gl.UNSIGNED_BYTE,
            .R16F, .Rg16F, .Rgba16F, .R32F, .Rgba32F, .Depth32F => gl.FLOAT,
            .Depth16 => gl.UNSIGNED_SHORT,
            .Depth24 => gl.UNSIGNED_INT,
            .Depth24Stencil8 => gl.UNSIGNED_INT_24_8,
        };
    }
};

pub const CubeFace = enum(u32) {
    Front = gl.TEXTURE_CUBE_MAP_NEGATIVE_Z,
    Back = gl.TEXTURE_CUBE_MAP_POSITIVE_Z,
    Left = gl.TEXTURE_CUBE_MAP_NEGATIVE_X,
    Right = gl.TEXTURE_CUBE_MAP_POSITIVE_X,
    Top = gl.TEXTURE_CUBE_MAP_POSITIVE_Y,
    Bottom = gl.TEXTURE_CUBE_MAP_NEGATIVE_Y,

    pub const all = [_]CubeFace{ .Right, .Left, .Top, .Bottom, .Back, .Front };

    pub fn glTarget(self: CubeFace) u32 {
        return @intFromEnum(self);
    }

    pub fn index(self: CubeFace) u32 {
        return @intFromEnum(self) - gl.TEXTURE_CUBE_MAP_POSITIVE_X;
    }

    pub fn dir(self: CubeFace) Vec3 {
        return switch (self) {
            .Right => .{ 1, 0, 0 },
            .Left => .{ -1, 0, 0 },
            .Top => .{ 0, 1, 0 },
            .Bottom => .{ 0, -1, 0 },
            .Back => .{ 0, 0, 1 },
            .Front => .{ 0, 0, -1 },
        };
    }

    pub fn up(self: CubeFace) Vec3 {
        return switch (self) {
            .Top => .{ 0, 0, 1 },
            .Bottom => .{ 0, 0, -1 },
            else => .{ 0, -1, 0 },
        };
    }
};

pub const TextureFilter = enum { Nearest, Linear };

pub const TextureOptions = struct {
    filter: TextureFilter = .Linear,
    mipmaps: bool = true,
    repeat: bool = true,
    srgb: bool = false,

    fn internalFormat(options: TextureOptions) TextureFormat {
        return if (options.srgb) .Srgb8Alpha8 else .Rgba8;
    }
};

pub const TextureTargetOptions = struct {
    filter: TextureFilter = .Linear,
    mipmaps: bool = false,
    compare: ?Func = null,
    border_lit: bool = false,
};

fn genTexture(target: u32) u32 {
    var id: u32 = 0;
    gl.GenTextures(1, @ptrCast(&id));
    gl.BindTexture(target, id);
    return id;
}

fn setSampler(target: u32, filter: TextureFilter, mipmaps: bool, wrap_mode: TextureWrap, compare: ?Func) void {
    // cube lookup by direction (no border to sample)
    const is_cube = target == gl.TEXTURE_CUBE_MAP or target == gl.TEXTURE_CUBE_MAP_ARRAY;
    const wrap = if (is_cube and wrap_mode == .LitBorder) TextureWrap.Clamp else wrap_mode;

    const mag: i32 = if (filter == .Linear) gl.LINEAR else gl.NEAREST;
    const min: i32 = switch (filter) {
        .Linear => if (mipmaps) gl.LINEAR_MIPMAP_LINEAR else gl.LINEAR,
        .Nearest => if (mipmaps) gl.NEAREST_MIPMAP_NEAREST else gl.NEAREST,
    };
    const gl_wrap: i32 = @intCast(@intFromEnum(wrap));

    gl.TexParameteri(target, gl.TEXTURE_WRAP_S, gl_wrap);
    gl.TexParameteri(target, gl.TEXTURE_WRAP_T, gl_wrap);
    if (is_cube) gl.TexParameteri(target, gl.TEXTURE_WRAP_R, gl_wrap);
    gl.TexParameteri(target, gl.TEXTURE_MIN_FILTER, min);
    gl.TexParameteri(target, gl.TEXTURE_MAG_FILTER, mag);

    if (wrap == .LitBorder) {
        const border = [4]f32{ 1, 1, 1, 1 };
        gl.TexParameterfv(target, gl.TEXTURE_BORDER_COLOR, &border);
    }
    if (compare) |func| {
        gl.TexParameteri(target, gl.TEXTURE_COMPARE_MODE, gl.COMPARE_REF_TO_TEXTURE);
        gl.TexParameteri(target, gl.TEXTURE_COMPARE_FUNC, @intCast(@intFromEnum(func)));
    }
    if (mipmaps) gl.GenerateMipmap(target);
}

pub const Framebuffer = struct {
    id: u32 = 0,
    width: u32 = 0,
    height: u32 = 0,

    const Self = @This();
    pub const max_color = 8;

    pub fn init() Self {
        var fb: Self = .{};
        gl.GenFramebuffers(1, @ptrCast(&fb.id));
        return fb;
    }

    pub fn deinit(self: *Self) void {
        if (self.id != 0) gl.DeleteFramebuffers(1, @ptrCast(&self.id));
        self.* = .{};
    }

    // 2D Textures

    pub fn color(self: *Self, slot: u32, tex: Texture) void {
        std.debug.assert(tex.kind == .Tex2D and !tex.format.isDepth() and slot < max_color);
        self.bind();
        gl.FramebufferTexture2D(gl.FRAMEBUFFER, gl.COLOR_ATTACHMENT0 + slot, gl.TEXTURE_2D, tex.id, 0);
        self.width = tex.width;
        self.height = tex.height;
    }

    pub fn depth(self: *Self, tex: Texture) void {
        std.debug.assert(tex.kind == .Tex2D and tex.format.isDepth());
        self.bind();
        gl.FramebufferTexture2D(gl.FRAMEBUFFER, depthPoint(tex.format), gl.TEXTURE_2D, tex.id, 0);
        self.width = tex.width;
        self.height = tex.height;
    }

    // One face of a Cubemap

    pub fn colorFace(self: *Self, slot: u32, cube: Texture, face: CubeFace) void {
        std.debug.assert(cube.kind == .Cube and !cube.format.isDepth() and slot < max_color);
        self.bind();
        gl.FramebufferTexture2D(gl.FRAMEBUFFER, gl.COLOR_ATTACHMENT0 + slot, face.glTarget(), cube.id, 0);
        self.width = cube.width;
        self.height = cube.height;
    }

    pub fn depthFace(self: *Self, cube: Texture, face: CubeFace) void {
        std.debug.assert(cube.kind == .Cube and cube.format.isDepth());
        self.bind();
        gl.FramebufferTexture2D(gl.FRAMEBUFFER, depthPoint(cube.format), face.glTarget(), cube.id, 0);
        self.width = cube.width;
        self.height = cube.height;
    }

    // One layer of an array. layer - cube *6 + face for CubeArray

    pub fn colorLayer(self: *Self, slot: u32, array: TextureArray, layer: u32) void {
        std.debug.assert(!array.format.isDepth() and layer < array.layers and slot < max_color);
        self.bind();
        gl.FramebufferTextureLayer(gl.FRAMEBUFFER, gl.COLOR_ATTACHMENT0 + slot, array.id, 0, @intCast(layer));
        self.width = array.width;
        self.height = array.height;
    }

    pub fn depthLayer(self: *Self, array: TextureArray, layer: u32) void {
        std.debug.assert(array.format.isDepth() and layer < array.layers);
        self.bind();
        gl.FramebufferTextureLayer(gl.FRAMEBUFFER, depthPoint(array.format), array.id, 0, @intCast(layer));
        self.width = array.width;
        self.height = array.height;
    }

    /// color_count = 0 means depth only
    /// only call once after first attachments
    pub fn finish(self: Self, color_count: u32) !void {
        std.debug.assert(color_count <= max_color);
        self.bind();

        if (color_count == 0) {
            gl.DrawBuffer(gl.NONE);
            gl.ReadBuffer(gl.NONE);
        } else {
            var bufs: [max_color]u32 = undefined;
            for (0..color_count) |i| bufs[i] = gl.COLOR_ATTACHMENT0 + @as(u32, @intCast(i));
            gl.DrawBuffers(@intCast(color_count), &bufs);
        }

        const status = gl.CheckFramebufferStatus(gl.FRAMEBUFFER);
        if (status != gl.FRAMEBUFFER_COMPLETE) {
            log.err("framebuffer incomplete: 0x{x}", .{status});
            return error.FramebufferIncomplete;
        }
    }

    fn bind(self: Self) void {
        gl.BindFramebuffer(gl.FRAMEBUFFER, self.id);
    }

    fn depthPoint(format: TextureFormat) u32 {
        return if (format == .Depth24Stencil8) gl.DEPTH_STENCIL_ATTACHMENT else gl.DEPTH_ATTACHMENT;
    }
};

pub const Image = struct {
    width: u32,
    height: u32,
    /// RGBA8, packed, owned
    pixels: []u8,

    pub const Codec = enum {
        Png,
        Bmp,
    };

    pub fn decode(allocator: mem.Allocator, codec: Codec, data: []const u8) !Image {
        const io = sdl.SDL_IOFromConstMem(data.ptr, data.len) orelse {
            logSdlError();
            return error.ImageLoadFailed;
        };
        const loaded = (switch (codec) {
            .Png => sdl.SDL_LoadPNG_IO(io, true),
            .Bmp => sdl.SDL_LoadBMP_IO(io, true),
        }) orelse {
            logSdlError();
            return error.ImageLoadFailed;
        };
        defer sdl.SDL_DestroySurface(loaded);

        const surf = sdl.SDL_ConvertSurface(loaded, sdl.SDL_PIXELFORMAT_RGBA32) orelse {
            logSdlError();
            return error.ImageConvertFailed;
        };
        defer sdl.SDL_DestroySurface(surf);

        const w: usize = @intCast(surf.*.w);
        const h: usize = @intCast(surf.*.h);
        if (@as(usize, @intCast(surf.*.pitch)) != w * 4) return error.UnexpectedPitch;
        const pitch: usize = @intCast(surf.*.pitch);
        const copy = try allocator.alloc(u8, w * h * 4);
        errdefer allocator.free(copy);
        const src: [*]const u8 = @ptrCast(surf.*.pixels.?);
        for (0..h) |y| @memcpy(copy[y * w * 4 ..][0 .. w * 4], src[y * pitch ..][0 .. w * 4]);
        return .{ .width = @intCast(w), .height = @intCast(h), .pixels = copy };
    }

    pub fn deinit(self: Image, allocator: mem.Allocator) void {
        allocator.free(self.pixels);
    }
};

pub const TextureArray = struct {
    id: u32,
    kind: Kind,
    format: TextureFormat,
    width: u32,
    height: u32,
    /// CubeArray is cubes * 6 for the amount of layers
    layers: u32,

    pub const Kind = enum(u32) {
        Array2D = gl.TEXTURE_2D_ARRAY,
        CubeArray = gl.TEXTURE_CUBE_MAP_ARRAY,
    };

    const Self = @This();

    /// Array2D only
    pub fn fromRgba8(width: u32, height: u32, layers: []const []const u8, options: TextureOptions) Self {
        const kind = Kind.Array2D;
        const target = @intFromEnum(kind);
        const format = options.internalFormat();
        const id = genTexture(@intFromEnum(kind));
        image3D(kind, format, width, height, @intCast(layers.len), null);
        for (layers, 0..) |layer, i| {
            std.debug.assert(layer.len == @as(usize, width) * height * 4);
            gl.TexSubImage3D(target, 0, 0, 0, @intCast(i), @intCast(width), @intCast(height), 1, gl.RGBA, gl.UNSIGNED_BYTE, layer.ptr);
        }
        setSampler(target, options.filter, options.mipmaps, if (options.repeat) .Repeat else .Clamp, null);
        return .{
            .id = id,
            .kind = kind,
            .format = format,
            .width = width,
            .height = height,
            .layers = @intCast(layers.len),
        };
    }

    /// Array2D -> count = layers. CubeArray -> count = cube count
    pub fn empty(kind: Kind, width: u32, height: u32, count: u32, format: TextureFormat, options: TextureTargetOptions) Self {
        std.debug.assert(kind != .CubeArray or width == height);
        const layers = if (kind == .CubeArray) count * 6 else count;
        const id = genTexture(@intFromEnum(kind));
        image3D(kind, format, width, height, layers, null);
        setSampler(@intFromEnum(kind), options.filter, options.mipmaps, if (options.border_lit) .LitBorder else .Clamp, options.compare);
        return .{ .id = id, .kind = kind, .format = format, .width = width, .height = height, .layers = layers };
    }

    pub fn cubes(self: Self) u32 {
        std.debug.assert(self.kind == .CubeArray);
        return self.layers / 6;
    }

    pub fn deinit(self: Self) void {
        gl.DeleteTextures(1, @ptrCast(&self.id));
    }

    fn image3D(kind: Kind, format: TextureFormat, width: u32, height: u32, depth: u32, pixels: ?*const anyopaque) void {
        gl.TexImage3D(
            @intFromEnum(kind),
            0,
            @intCast(@intFromEnum(format)),
            @intCast(width),
            @intCast(height),
            @intCast(depth),
            0,
            format.glUploadFormat(),
            format.glUploadType(),
            pixels,
        );
    }
};

pub const Texture = struct {
    id: u32,
    kind: Kind,
    format: TextureFormat,
    width: u32,
    height: u32,

    pub const Kind = enum(u32) {
        Tex2D = gl.TEXTURE_2D,
        Cube = gl.TEXTURE_CUBE_MAP,
    };

    const Self = @This();

    // 2D Texture

    pub fn fromRgba8(width: u32, height: u32, pixels: []const u8, options: TextureOptions) Self {
        std.debug.assert(pixels.len == @as(usize, width) * height * 4);

        const kind = Kind.Tex2D;
        const target = @intFromEnum(kind);

        const format = options.internalFormat();
        const id = genTexture(target);
        image2D(target, format, width, height, pixels.ptr);
        setSampler(target, options.filter, options.mipmaps, if (options.repeat) .Repeat else .Clamp, null);
        return .{
            .id = id,
            .kind = kind,
            .format = format,
            .width = width,
            .height = height,
        };
    }

    pub fn fromImage(img: Image, options: TextureOptions) Self {
        return fromRgba8(img.width, img.height, img.pixels, options);
    }

    // Cube Map Texture

    pub fn cubeFromRgba8(size: u32, faces: [6][]const u8, options: TextureOptions) Self {
        const kind = Kind.Cube;
        const target = @intFromEnum(kind);
        const format = options.internalFormat();
        const id = genTexture(target);
        for (CubeFace.all, faces) |face_target, face| {
            std.debug.assert(face.len == @as(usize, size) * size * 4);
            image2D(face_target.glTarget(), format, size, size, face.ptr);
        }
        setSampler(target, options.filter, options.mipmaps, .Clamp, null);
        return .{
            .id = id,
            .kind = kind,
            .format = format,
            .width = size,
            .height = size,
        };
    }

    pub fn cubeFromImages(images: [6]Image, options: TextureOptions) !Self {
        const size = images[0].width;
        var faces: [6][]const u8 = undefined;
        for (images, 0..) |img, face| {
            if (img.width != img.height) return error.CubemapFaceIsNotSquare;
            if (img.width != size) return error.CubemapFaceDoesNotMatch;
            faces[face] = img.pixels;
        }
        return cubeFromRgba8(size, faces, options);
    }

    /// uv_rect = {u0, v0, u1, v1}
    pub fn cubeFromAtlas(img: Image, uv_rects: [6][4]f32, options: TextureOptions) !Self {
        const kind = Kind.Cube;
        const target = @intFromEnum(kind);
        var rects: [6][4]u32 = undefined;
        var size: u32 = 0;
        for (uv_rects, 0..) |r, i| {
            const x0 = uvToPixel(r[0], img.width);
            const y0 = uvToPixel(r[1], img.height);
            const x1 = uvToPixel(r[2], img.width);
            const y1 = uvToPixel(r[3], img.height);
            if (x1 <= x0 or y1 <= y0) return error.BadFaceRect;
            if (x1 - x0 != y1 - y0) return error.CubemapFaceIsNotSquare;
            if (i == 0) size = x1 - x0 else if (size != x1 - x0) return error.CubemapFaceDoesNotMatch;
            rects[i] = .{ x0, y0, x1, y1 };
        }

        const format = options.internalFormat();
        const id = genTexture(target);
        gl.PixelStorei(gl.UNPACK_ROW_LENGTH, @intCast(img.width));
        for (CubeFace.all, rects) |face_target, rect| {
            gl.PixelStorei(gl.UNPACK_SKIP_PIXELS, @intCast(rect[0]));
            gl.PixelStorei(gl.UNPACK_SKIP_ROWS, @intCast(rect[1]));
            image2D(face_target.glTarget(), format, size, size, img.pixels.ptr);
        }
        gl.PixelStorei(gl.UNPACK_ROW_LENGTH, 0);
        gl.PixelStorei(gl.UNPACK_SKIP_PIXELS, 0);
        gl.PixelStorei(gl.UNPACK_SKIP_ROWS, 0);

        setSampler(target, options.filter, options.mipmaps, .Clamp, null);
        return .{
            .id = id,
            .kind = kind,
            .format = format,
            .width = size,
            .height = size,
        };
    }

    // Render Targets

    pub fn empty(width: u32, height: u32, format: TextureFormat, options: TextureTargetOptions) Self {
        return emptyOfKind(.Tex2D, width, height, format, options);
    }

    pub fn emptyCube(size: u32, format: TextureFormat, options: TextureTargetOptions) Self {
        return emptyOfKind(.Cube, size, size, format, options);
    }

    pub fn generateMipmaps(self: Self) void {
        gl.BindTexture(@intFromEnum(self.kind), self.id);
        gl.GenerateMipmap(@intFromEnum(self.kind));
    }

    // Placeholders

    pub fn solid(kind: Kind, color: Rgba8) Self {
        return fromSquare(kind, 1, &color, .{ .filter = .Nearest, .mipmaps = false, .repeat = false });
    }

    pub fn checkerboard(kind: Kind, comptime cells: usize, on_col: Rgba8, off_col: Rgba8) Self {
        const dim = cells * cells;
        var px: [dim * dim * 4]u8 = undefined;
        for (0..dim) |y| {
            for (0..dim) |x| {
                const on = ((x / cells) + (y / cells)) % 2 == 0;
                const i = (y * dim + x) * 4;
                px[i..][0..4].* = if (on) on_col else off_col;
            }
        }
        return fromSquare(kind, @intCast(dim), &px, .{ .filter = .Nearest, .mipmaps = false });
    }

    pub fn deinit(self: Self) void {
        gl.DeleteTextures(1, @ptrCast(&self.id));
    }

    // Internals

    fn emptyOfKind(kind: Kind, width: u32, height: u32, format: TextureFormat, options: TextureTargetOptions) Self {
        const target = @intFromEnum(kind);
        const id = genTexture(target);
        switch (kind) {
            .Tex2D => image2D(gl.TEXTURE_2D, format, width, height, null),
            .Cube => for (CubeFace.all) |face_target| image2D(face_target.glTarget(), format, width, height, null),
        }
        setSampler(
            target,
            options.filter,
            options.mipmaps,
            if (options.border_lit) .LitBorder else .Clamp,
            options.compare,
        );
        return .{
            .id = id,
            .kind = kind,
            .format = format,
            .width = width,
            .height = height,
        };
    }

    fn fromSquare(kind: Kind, size: u32, pixels: []const u8, options: TextureOptions) Self {
        return switch (kind) {
            .Tex2D => fromRgba8(size, size, pixels, options),
            .Cube => cubeFromRgba8(size, .{ pixels, pixels, pixels, pixels, pixels, pixels }, options),
        };
    }

    fn image2D(target: u32, format: TextureFormat, width: u32, height: u32, pixels: ?*const anyopaque) void {
        gl.TexImage2D(
            target,
            0,
            @intCast(@intFromEnum(format)),
            @intCast(width),
            @intCast(height),
            0,
            format.glUploadFormat(),
            format.glUploadType(),
            pixels,
        );
    }

    fn uvToPixel(uv: f32, size_px: u32) u32 {
        const size: f32 = @floatFromInt(size_px);
        return @intFromFloat(math.clamp(@round(uv * size), 0, size));
    }
};

pub const Mesh = struct {
    vao: u32 = 0,
    vbo: u32 = 0,
    ibo: u32 = 0,
    count: i32 = 0,
    indexed: bool = false,

    pub const NormalGen = enum {
        Auto, // if every vertex provides a normal then use normals, else use compute smooth
        Provided, // uses provided normals
        Smooth, // average face normals at shared vertices (needs indices)
        Flat, // one normal per triangle (duplicates vertices)
    };

    pub const Options = struct {
        normal_gen: NormalGen = .Auto,
    };

    const Self = @This();

    pub fn init(allocator: mem.Allocator, vertices: []const Vertex, indices: ?[]const u32, options: Options) !Self {
        if (indices) |idx| for (idx) |i| if (i >= vertices.len) return error.IndexOutOfRange;
        var mode = options.normal_gen;
        if (mode == .Auto) {
            mode = .Provided;
            for (vertices) |v| {
                if (zm.lengthSq3(zm.loadArr3(v.normal))[0] == 0.0) {
                    mode = .Smooth;
                    break;
                }
            }
        }

        if (mode == .Smooth and indices == null) mode = .Flat;

        switch (mode) {
            .Auto, .Provided => return upload(vertices, indices),
            .Smooth => {
                const copy = try allocator.dupe(Vertex, vertices);
                defer allocator.free(copy);
                computeSmooth(copy, indices.?);
                return upload(copy, indices);
            },
            .Flat => {
                const count = if (indices) |idx| idx.len else vertices.len;
                const out = try allocator.alloc(Vertex, count);
                defer allocator.free(out);
                for (0..count) |i| {
                    out[i] = vertices[if (indices) |idx| idx[i] else i];
                }
                var t: usize = 0;
                while (t + 2 < count) : (t += 3) {
                    const n = safeNormalize3(faceNormal(out[t].pos, out[t + 1].pos, out[t + 2].pos));
                    zm.storeArr3(&out[t].normal, n);
                    zm.storeArr3(&out[t + 1].normal, n);
                    zm.storeArr3(&out[t + 2].normal, n);
                }
                return upload(out, null);
            },
        }
    }

    pub fn deinit(self: *Self) void {
        if (self.ibo != 0) gl.DeleteBuffers(1, @ptrCast(&self.ibo));
        if (self.vbo != 0) gl.DeleteBuffers(1, @ptrCast(&self.vbo));
        if (self.vao != 0) gl.DeleteVertexArrays(1, @ptrCast(&self.vao));
        self.* = .{};
    }

    fn upload(vertices: []const Vertex, indices: ?[]const u32) Self {
        var m: Self = .{};
        gl.GenVertexArrays(1, @ptrCast(&m.vao));
        gl.GenBuffers(1, @ptrCast(&m.vbo));
        gl.BindVertexArray(m.vao);

        gl.BindBuffer(gl.ARRAY_BUFFER, m.vbo);
        gl.BufferData(
            gl.ARRAY_BUFFER,
            @intCast(vertices.len * @sizeOf(Vertex)),
            vertices.ptr,
            gl.STATIC_DRAW,
        );

        if (indices) |idx| {
            m.indexed = true;
            m.count = @intCast(idx.len);
            gl.GenBuffers(1, @ptrCast(&m.ibo));
            gl.BindBuffer(gl.ELEMENT_ARRAY_BUFFER, m.ibo);
            gl.BufferData(
                gl.ELEMENT_ARRAY_BUFFER,
                @intCast(idx.len * @sizeOf(u32)),
                idx.ptr,
                gl.STATIC_DRAW,
            );
        } else {
            m.indexed = false;
            m.count = @intCast(vertices.len);
        }

        const stride = @sizeOf(Vertex);
        gl.EnableVertexAttribArray(0);
        gl.VertexAttribPointer(0, 3, gl.FLOAT, gl.FALSE, stride, @offsetOf(Vertex, "pos"));

        gl.EnableVertexAttribArray(1);
        gl.VertexAttribPointer(1, 2, gl.FLOAT, gl.FALSE, stride, @offsetOf(Vertex, "uv"));

        gl.EnableVertexAttribArray(2);
        gl.VertexAttribPointer(2, 3, gl.FLOAT, gl.FALSE, stride, @offsetOf(Vertex, "normal"));

        gl.BindVertexArray(0);

        return m;
    }

    fn computeSmooth(v: []Vertex, idx: []const u32) void {
        for (v) |*x| x.normal = .{ 0, 0, 0 };

        var t: usize = 0;
        while (t + 2 < idx.len) : (t += 3) {
            const tri = [3]u32{ idx[t], idx[t + 1], idx[t + 2] };
            const n = faceNormal(v[tri[0]].pos, v[tri[1]].pos, v[tri[2]].pos);
            for (tri) |i| {
                zm.storeArr3(&v[i].normal, zm.loadArr3(v[i].normal) + n);
            }
        }
        for (v) |*x| {
            zm.storeArr3(&x.normal, safeNormalize3(zm.loadArr3(x.normal)));
        }
    }
};

pub fn StorageBuffer(comptime T: type) type {
    return struct {
        id: u32 = 0,
        capacity: usize = 0,

        pub const Usage = enum(u32) {
            StreamDraw = gl.STREAM_DRAW,
            StreamRead = gl.STREAM_READ,
            StreamCopy = gl.STREAM_COPY,
            StaticDraw = gl.STATIC_DRAW,
            StaticRead = gl.STATIC_READ,
            StaticCopy = gl.STATIC_COPY,
            DynamicDraw = gl.DYNAMIC_DRAW,
            DynamicRead = gl.DYNAMIC_READ,
            DynamicCopy = gl.DYNAMIC_COPY,
        };

        const Self = @This();

        pub fn init() Self {
            var id: u32 = 0;
            gl.GenBuffers(1, @ptrCast(&id));
            return .{ .id = id, .capacity = 0 };
        }

        pub fn deinit(self: *Self) void {
            if (self.id != 0) {
                gl.DeleteBuffers(1, @ptrCast(&self.id));
                self.id = 0;
                self.capacity = 0;
            }
        }

        pub fn upload(self: *Self, data: []const T, usage: Usage) void {
            if (data.len == 0) return;

            var prev_binding: i32 = 0;
            gl.GetIntegerv(gl.SHADER_STORAGE_BUFFER_BINDING, @ptrCast(&prev_binding));

            gl.BindBuffer(gl.SHADER_STORAGE_BUFFER, self.id);

            const byte_len: isize = @intCast(data.len * @sizeOf(T));
            if (data.len > self.capacity) {
                gl.BufferData(gl.SHADER_STORAGE_BUFFER, byte_len, data.ptr, @intFromEnum(usage));
                self.capacity = data.len;
            } else {
                gl.BufferSubData(gl.SHADER_STORAGE_BUFFER, 0, byte_len, data.ptr);
            }

            gl.BindBuffer(gl.SHADER_STORAGE_BUFFER, @intCast(prev_binding));
        }

        pub fn bindBase(self: Self, binding_index: u32) void {
            gl.BindBufferBase(gl.SHADER_STORAGE_BUFFER, binding_index, self.id);
        }
    };
}

pub const Shader = struct {
    program: u32,

    const Self = @This();

    pub fn init(allocator: mem.Allocator, vertex_srcs: []const []const u8, fragment_srcs: []const []const u8) !Self {
        if (vertex_srcs.len == 0 or fragment_srcs.len == 0) return error.MissingShaderSources;

        // u32
        const program = gl.CreateProgram();
        errdefer gl.DeleteProgram(program);

        for (vertex_srcs) |src| {
            const vertex_shader = try compile(allocator, gl.VERTEX_SHADER, src);
            defer gl.DeleteShader(vertex_shader);

            gl.AttachShader(program, vertex_shader);
        }
        for (fragment_srcs) |src| {
            const fragment_shader = try compile(allocator, gl.FRAGMENT_SHADER, src);
            defer gl.DeleteShader(fragment_shader);

            gl.AttachShader(program, fragment_shader);
        }

        gl.LinkProgram(program);

        var status: [1]i32 = undefined;
        gl.GetProgramiv(program, gl.LINK_STATUS, &status);
        if (status[0] == gl.FALSE) {
            logProgramInfo(allocator, program);
            return error.ProgramLinkFailed;
        }
        return .{ .program = program };
    }

    pub fn set(self: Self, name: [:0]const u8, value: anytype) void {
        self.setAt(self.loc(name), value);
    }

    pub fn setAt(self: Self, l: i32, value: anytype) void {
        if (l < 0) return;

        switch (@TypeOf(value)) {
            f32, comptime_float => gl.ProgramUniform1f(self.program, l, value),
            i32, comptime_int => gl.ProgramUniform1i(self.program, l, value),
            bool => gl.ProgramUniform1i(self.program, l, @intFromBool(value)),
            [2]f32 => gl.ProgramUniform2fv(self.program, l, 1, @ptrCast(&value)),
            [3]f32 => gl.ProgramUniform3fv(self.program, l, 1, @ptrCast(&value)),
            [4]f32 => gl.ProgramUniform4fv(self.program, l, 1, @ptrCast(&value)),
            [16]f32 => gl.ProgramUniformMatrix4fv(self.program, l, 1, gl.FALSE, @ptrCast(&value)),
            else => @compileError("unsupported uniform type: " ++ @typeName(@TypeOf(value))),
        }
    }

    pub fn use(self: Self) void {
        gl.UseProgram(self.program);
    }

    pub fn deinit(self: Self) void {
        gl.DeleteProgram(self.program);
    }

    pub fn loc(self: Self, name: [:0]const u8) i32 {
        return gl.GetUniformLocation(self.program, name.ptr);
    }

    fn compile(allocator: mem.Allocator, kind: u32, src: []const u8) !u32 {
        const shader = gl.CreateShader(kind);
        errdefer gl.DeleteShader(shader);

        const ptr = src.ptr;
        const len: i32 = @intCast(src.len);
        gl.ShaderSource(shader, 1, @ptrCast(&ptr), @ptrCast(&len));
        gl.CompileShader(shader);

        var status: [1]i32 = undefined;
        gl.GetShaderiv(shader, gl.COMPILE_STATUS, &status);

        if (status[0] == gl.FALSE) {
            logShaderInfo(allocator, shader);
            return error.ShaderCompileFailed;
        }
        return shader;
    }

    fn logShaderInfo(allocator: mem.Allocator, shader: u32) void {
        var log_len: [1]i32 = .{0};
        gl.GetShaderiv(shader, gl.INFO_LOG_LENGTH, &log_len);

        if (log_len[0] <= 1) return;

        const buf = allocator.alloc(u8, @intCast(log_len[0])) catch return;
        defer allocator.free(buf);

        gl.GetShaderInfoLog(shader, @intCast(buf.len), null, buf.ptr);
        log.err("Shader compile error:\n{s}", .{buf});
    }

    fn logProgramInfo(allocator: mem.Allocator, program: u32) void {
        var log_len: [1]i32 = .{0};
        gl.GetProgramiv(program, gl.INFO_LOG_LENGTH, &log_len);

        if (log_len[0] <= 1) return;

        const buf = allocator.alloc(u8, @intCast(log_len[0])) catch return;
        defer allocator.free(buf);

        gl.GetProgramInfoLog(program, @intCast(buf.len), null, buf.ptr);
        log.err("Program link error:\n{s}", .{buf});
    }
};

pub const Renderer = struct {
    allocator: mem.Allocator,
    procs: gl.ProcTable,

    clear_color: RgbaF32,

    pub const DepthState = struct {
        depth_test: bool = true,
        write: bool = true,
        func: Func = .Less,
    };

    pub const BlendMode = enum {
        None,
        Alpha,
        Additive,
    };

    pub const CullMode = enum {
        None,
        Back,
        Front,
    };

    pub const FrontFace = enum(u32) {
        CounterClockWise = gl.CCW,
        ClockWise = gl.CW,
    };

    pub const Primitive = enum(u32) {
        Triangles = gl.TRIANGLES,
        TriangleStrip = gl.TRIANGLE_STRIP,
        Lines = gl.LINES,
        LineStrip = gl.LINE_STRIP,
        Points = gl.POINTS,
    };

    pub const CullState = struct {
        mode: CullMode = .Back,
        front_face: FrontFace = .CounterClockWise,
    };

    pub const AntiAliasing = union(enum) {
        none: void,
        msaa: struct {
            sample_shading: bool = false,
            min_sample_shading: f32 = 1.0,
        },
    };

    pub const DepthBias = struct {
        factor: f32,
        units: f32,
    };

    pub const InitOptions = struct {
        anti_aliasing: AntiAliasing = .{ .msaa = .{} },
        clear_color: RgbaF32 = .{ 0, 0, 0, 0 },
    };

    pub const ClearOptions = struct {
        color: ?RgbaF32 = null,
        depth: ?f32 = null,
    };

    pub const DrawOptions = struct {
        primitive: Primitive = .Triangles,
        instances: u32 = 1,
        first: u32 = 0,
        count: ?u32 = null,
    };

    pub const Target = union(enum) {
        window: *Window,
        framebuffer: Framebuffer,
    };

    const Self = @This();

    // deprecated, use your own uniform variables
    // const loc = struct {
    //     const model = 0;
    //     const view_proj = 1;
    //     const texture = 2;
    // };

    pub fn init(allocator: mem.Allocator, options: InitOptions) !*Self {
        const self = try allocator.create(Self);
        errdefer allocator.destroy(self);
        self.allocator = allocator;
        self.clear_color = options.clear_color;

        if (!self.procs.init(glProcLoader)) return error.GlLoadFailed;
        gl.makeProcTableCurrent(&self.procs);

        if (options.anti_aliasing == .msaa) {
            gl.Enable(gl.MULTISAMPLE);
            if (options.anti_aliasing.msaa.sample_shading) {
                gl.Enable(gl.SAMPLE_SHADING);
                gl.MinSampleShading(options.anti_aliasing.msaa.min_sample_shading);
            }
        }

        gl.Enable(gl.TEXTURE_CUBE_MAP_SEAMLESS);

        return self;
    }

    pub fn deinit(self: *Self) void {
        gl.makeProcTableCurrent(null);
        self.allocator.destroy(self);
    }

    pub fn setDepthBias(_: *Self, bias: ?DepthBias) void {
        if (bias) |b| {
            gl.Enable(gl.POLYGON_OFFSET_FILL);
            gl.PolygonOffset(b.factor, b.units);
        } else {
            gl.Disable(gl.POLYGON_OFFSET_FILL);
        }
    }

    pub fn setDepthState(_: *Self, state: DepthState) void {
        if (state.depth_test) gl.Enable(gl.DEPTH_TEST) else gl.Disable(gl.DEPTH_TEST);
        gl.DepthMask(if (state.write) gl.TRUE else gl.FALSE);
        gl.DepthFunc(@intFromEnum(state.func));
    }

    pub fn setCullState(_: *Self, state: CullState) void {
        switch (state.mode) {
            .None => gl.Disable(gl.CULL_FACE),
            .Back, .Front => {
                gl.Enable(gl.CULL_FACE);
                gl.CullFace(if (state.mode == .Back) gl.BACK else gl.FRONT);
                gl.FrontFace(@intFromEnum(state.front_face));
            },
        }
    }

    pub fn setViewport(_: *Self, vp: Viewport) void {
        gl.Viewport(vp[0], vp[1], vp[2], vp[3]);
    }

    pub fn setBlend(_: *Self, mode: BlendMode) void {
        switch (mode) {
            .None => gl.Disable(gl.BLEND),
            .Alpha => {
                gl.Enable(gl.BLEND);
                gl.BlendFunc(gl.SRC_ALPHA, gl.ONE_MINUS_SRC_ALPHA);
            },
            .Additive => {
                gl.Enable(gl.BLEND);
                gl.BlendFunc(gl.SRC_ALPHA, gl.ONE);
            },
        }
    }

    // deprecated, use beginPass()
    // pub fn beginFrame(self: *Self, window: *Window) void {
    //     window.makeCurrent();
    //     gl.BindFramebuffer(gl.FRAMEBUFFER, 0);
    //
    //     const s = window.size();
    //     gl.Viewport(0, 0, s[0], s[1]);
    //     gl.DepthMask(gl.TRUE);
    //     gl.ClearColor(self.clear_color[0], self.clear_color[1], self.clear_color[2], self.clear_color[3]);
    //     gl.Clear(gl.COLOR_BUFFER_BIT | gl.DEPTH_BUFFER_BIT);
    // }

    pub fn beginPass(self: *Self, target: Target, options: ClearOptions) void {
        switch (target) {
            .window => |window| {
                window.makeCurrent();
                gl.BindFramebuffer(gl.FRAMEBUFFER, 0);
                const size = window.size();
                gl.Viewport(0, 0, size[0], size[1]);
            },
            .framebuffer => |framebuffer| {
                gl.BindFramebuffer(gl.FRAMEBUFFER, framebuffer.id);
                gl.Viewport(0, 0, @intCast(framebuffer.width), @intCast(framebuffer.height));
            },
        }
        self.clear(options);
    }

    pub fn clear(_: *Self, options: ClearOptions) void {
        var mask: u32 = 0;
        if (options.color) |color| {
            gl.ClearColor(color[0], color[1], color[2], color[3]);
            mask |= gl.COLOR_BUFFER_BIT;
        }
        if (options.depth) |depth| {
            gl.DepthMask(gl.TRUE);
            gl.ClearDepth(depth);
            mask |= gl.DEPTH_BUFFER_BIT;
        }
        if (mask != 0) gl.Clear(mask);
    }

    pub fn draw(_: *Self, mesh: Mesh, options: DrawOptions) void {
        const n: i32 = @intCast(options.count orelse @as(u32, @intCast(mesh.count)));
        if (n == 0) return;
        gl.BindVertexArray(mesh.vao);
        const prim = @intFromEnum(options.primitive);
        if (mesh.indexed) {
            const offset = @as(usize, options.first) * @sizeOf(u32); // byte offset in index buffer
            gl.DrawElementsInstanced(prim, n, gl.UNSIGNED_INT, offset, @intCast(options.instances));
        } else {
            gl.DrawArraysInstanced(prim, @intCast(options.first), n, @intCast(options.instances));
        }
    }

    // deprecated, make your own draw calls
    // pub fn drawMeshesInstanced(self: *Self, view_proj: Mat4, mesh: Mesh, models: *StorageBuffer(Mat4), texture: Texture, count: u32) void {
    //     gl.UniformMatrix4fv(loc.view_proj, 1, gl.FALSE, @ptrCast(&view_proj));
    //     gl.Uniform1i(loc.texture, 0);
    //     self.bindTexture(0, texture);
    //     models.bindBase(0);
    //     self.draw(mesh, .{ .instances = count });
    // }
    //
    // pub fn drawMesh(self: *Self, view_proj: Mat4, mesh: Mesh, model: Mat4, texture: Texture) void {
    //     if (mesh.count == 0) return;
    //
    //     gl.UniformMatrix4fv(loc.view_proj, 1, gl.FALSE, @ptrCast(&view_proj));
    //     gl.Uniform1i(loc.texture, 0);
    //     self.bindTexture(0, texture);
    //     gl.UniformMatrix4fv(loc.model, 1, gl.FALSE, @ptrCast(&model));
    //
    //     self.draw(mesh, .{});
    // }
    //
    // pub fn drawMeshes(self: *Self, view_proj: Mat4, mesh: Mesh, models: []const Mat4, texture: Texture) void {
    //     if (mesh.count == 0) return;
    //
    //     gl.UniformMatrix4fv(loc.view_proj, 1, gl.FALSE, @ptrCast(&view_proj));
    //     gl.Uniform1i(loc.texture, 0);
    //     self.bindTexture(0, texture);
    //
    //     gl.BindVertexArray(mesh.vao);
    //     for (models) |model| {
    //         gl.UniformMatrix4fv(loc.model, 1, gl.FALSE, @ptrCast(&model));
    //         self.draw(mesh, .{});
    //     }
    // }

    pub fn bindTexture(_: *Self, unit: u32, texture: Texture) void {
        gl.ActiveTexture(gl.TEXTURE0 + unit);
        gl.BindTexture(@intFromEnum(texture.kind), texture.id);
    }

    pub fn bindTextureArray(_: *Self, unit: u32, array: TextureArray) void {
        gl.ActiveTexture(gl.TEXTURE0 + unit);
        gl.BindTexture(@intFromEnum(array.kind), array.id);
    }

    fn glProcLoader(name: [*:0]const u8) ?gl.PROC {
        const p = sdl.SDL_GL_GetProcAddress(name);
        if (p == null) log.err("missing GL proc: {s}", .{name});
        return @ptrCast(p);
    }
};
