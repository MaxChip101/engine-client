# Engine Client

A modular client engine for game developers who wish to have control over the rendering and audio.

![image of examples/skybox_example](images/engine_showcase.png)

## Getting started

#### Add as Zig dependency

use `zig fetch` to get the dependency
```bash
zig fetch --save git+https://github.com/MaxChip101/engine-client
```

#### Import into project
in `build.zig`
```zig
const engine_mod = b.dependency("engine_client", .{
    .optimize = optimize,
    .target = target,
}).module("engine");

exe.root_module.addImport("engine", engine_mod);
```

## Usage

there are examples in the `examples` directory to see how to use the engine

