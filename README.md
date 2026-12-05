# tinybrowser-as3

[tinybrowser](https://github.com/tinybrowser-dev/tinybrowser)'s web engine
running inside a Flash movie. The engine is Rust: html5ever parsing, Stylo CSS,
Taffy layout and tiny-skia painting. It is compiled to WebAssembly, then to
AVM2 bytecode, and runs in [Ruffle](https://ruffle.rs).

**Demo:** https://roywiggins.github.io/tinybrowser-as3/

JavaScript is turned off. Everything else the engine does without JS should
work: HTML, CSS (flexbox, grid, gradients, shadows), images, SVG, links,
history and scrolling.

## Running it

Ruffle desktop (any site works, no CORS limits):

```
ruffle -m 100000 docs/tinybrowser.swf
ruffle -m 100000 -Purl=https://example.com/ docs/tinybrowser.swf
```

`-m 100000` raises Ruffle's script time limit. Ruffle desktop stops any script
that runs longer than 15 seconds, and a single paint or page load runs as one
long call. While a page loads or paints, the player looks frozen. That's
expected.

In a web page, Ruffle follows the browser's CORS rules, so most sites won't
load. The demo works around this with a service worker (`docs/sw.js`) that
serves bundled pages under the fictional host `demo.tinybrowser.test`.

## Speed (native Ruffle desktop)

Measured on a 2-core cloud VM with software GL, loading a small page with a
stylesheet and an image:

| Stage | Time |
|---|---|
| Engine boot | ~4 s |
| Fetch and parse a page | ~0.1–0.2 s per step |
| Paint, 800×556 | 0.4–1.1 s |

## How it works

```
tinybrowser (Rust) ──cargo──▶ wasm32-wasip1 ──Binaryen──▶ i32-only wasm ──wasm2swf──▶ SWF (AVM2)
```

1. **Engine build** (`patches/tinybrowser-flash.patch`). This adds
   `crates/wasm/src/flash.rs`, a flat C-style API (`tbf_*`) used in place of
   the component model, plus a frame scheduler. It also adds a switch that
   turns scripting off for every document, and keeps QuickJS from starting
   when scripting is off. Before that change, boot took 38 s instead of 4 s.
   Links are hit-tested natively, because tinybrowser's input pipeline runs
   through JavaScript.
2. **Lowering** (`tools/lower.sh`). Binaryen's wasm2js passes rewrite every
   64-bit integer op into 32-bit ones, because AVM2 has no 64-bit ints.
3. **wasm2swf** (`wasm2swf/`). A small compiler from wasm to ABC:
   - The wasm operand stack maps directly onto the AVM2 stack.
   - Each wasm function becomes a method on a singleton class.
   - Linear memory is the domain-memory `ByteArray`, accessed with the Alchemy
     opcodes (`li32`, `si32`, `lf64`, ...).
   - `br_table` becomes `lookupswitch`.
   - Compares fuse into conditional branches.
   - Hand-assembled glue provides WASI preview1, networking through
     `URLLoader`, and the UI: address bar, back/forward/reload, a page bitmap
     with `scrollRect` scrolling, and link clicks.

The engine paints the whole page (up to 2000 px tall) into one `BitmapData`,
and Flash scrolls that bitmap itself, so scrolling never repaints.

## Building

```
./build.sh
```

This clones upstream tinybrowser at a pinned commit, applies the patch,
downloads wasi-sdk, builds the engine, lowers it with Binaryen (from npm), and
compiles `docs/tinybrowser.swf`. You need rustup, Node.js and about 6 GB of
RAM.

wasm2swf works on other wasm too. For a `wasm32-wasip1` command-line program:

```
cargo build --release --target wasm32-wasip1
tools/lower.sh target/wasm32-wasip1/release/app.wasm app32.wasm
wasm2swf/target/release/wasm2swf app32.wasm app.swf
```

The program's stdout goes to `trace()`.

## Limitations

- No JavaScript.
- No text input into page forms (keyboard events go through JS in
  tinybrowser).
- Pages taller than 2000 px are cut off.
- Ruffle web: CORS applies to every fetch, and cookies and redirects are
  handled by the browser.
- Bold weights come out regular with the built-in fallback font.

## License

MIT. tinybrowser is MIT-licensed by its authors; see their repository.
