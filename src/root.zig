const std = @import("std");

const window = @import("windows.zig");
const renderer = @import("renderer.zig");
const input = @import("input.zig");
const audio = @import("audio.zig");

pub const version = "0.0.3";

pub const Window = window.Window;

pub const Input = input.Input;
pub const ButtonType = input.ButtonType;

pub const Renderer = renderer.Renderer;
pub const Mat4 = renderer.Mat4;
pub const Vec3 = renderer.Vec3;
pub const Rgba8 = renderer.Rgba8;
pub const RgbaF32 = renderer.RgbaF32;
pub const Viewport = renderer.Viewport;
pub const Vertex = renderer.Vertex;
pub const Func = renderer.Func;
pub const Image = renderer.Image;
pub const TextureFormat = renderer.TextureFormat;
pub const CubeFace = renderer.CubeFace;
pub const TextureFilter = renderer.TextureFilter;
pub const TextureOptions = renderer.TextureOptions;
pub const TextureTargetOptions = renderer.TextureTargetOptions;
pub const Framebuffer = renderer.Framebuffer;
pub const TextureArray = renderer.TextureArray;
pub const Texture = renderer.Texture;
pub const Mesh = renderer.Mesh;
pub const StorageBuffer = renderer.StorageBuffer;
pub const Shader = renderer.Shader;

pub const Audio = audio.Audio;
pub const AudioCallback = audio.Callback;
pub const Sound = audio.Sound;

test {
    std.testing.refAllDecls(@This());

    std.testing.refAllDecls(window);
    std.testing.refAllDecls(renderer);
    std.testing.refAllDecls(input);
    std.testing.refAllDecls(audio);
}
