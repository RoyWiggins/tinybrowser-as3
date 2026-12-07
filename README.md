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

`-m 100000` raises Ruffle's script time limit (15 seconds by default). Normal
pages stay well under it, but a large page's paint or load runs as one call,
and the player looks frozen while it works.

In a web page, Ruffle follows the browser's CORS rules, so most sites won't
load. The demo starts on bundled pages in `docs/sites/demo/`, which are
served from the same site, so they need no proxy.

## Adobe Flash Player

The SWF also runs in Adobe Flash Player 32 (tested with the standalone debug
projector), and paints faster there: 0.1–0.4 s instead of 0.2–1 s, and a
page with a stylesheet and an image loads about 1 s after pressing Enter.

- A local SWF can only fetch from servers that serve a `crossdomain.xml`.
  Add the SWF's folder to a file in
  `~/.macromedia/Flash_Player/#Security/FlashPlayerTrust/` to lift that.

## Speed (native Ruffle desktop)

Measured on a 2-core cloud VM with software GL:

| | Time after launch |
|---|---|
| Welcome page painted | 2.5 s |
| Test page with a stylesheet and an image, fully loaded | 4.3 s |
| Click a link → next page painted | ~5 s |
| One paint, 800×556 | 0.2–1 s |

Three fixes got here from about 45 s to first paint:

- **Ruffle's optimizer.** Ruffle optimizes each method the first time it runs,
  and its dead-store elimination pass takes minutes on huge methods. It skips
  methods with exception handlers, so wasm2swf gives big methods a no-op one.
- **No QuickJS at boot.** The HTML parser started a JavaScript realm before
  the first token, even with scripting off.
- **No QuickJS for the URL.** tinybrowser's `Tab::url()` evaluates
  `location.href`, which starts the JS engine (about 20 s under Ruffle). The
  address bar and link resolution read the session history instead.

## How it works

```
tinybrowser (Rust) ──cargo──▶ wasm32-wasip1 ──Binaryen──▶ i32-only wasm ──wasm2swf──▶ SWF (AVM2)
```

1. **Engine build** (`patches/tinybrowser-flash.patch`). This adds
   `crates/wasm/src/flash.rs`, a flat C-style API (`tbf_*`) used in place of
   the component model, plus a frame scheduler. It also adds a switch that
   turns scripting off for every document, and keeps QuickJS from starting
   when scripting is off. Links are hit-tested natively, and the current URL
   comes from the tab's session history, because tinybrowser's input pipeline
   and `Tab::url()` both go through JavaScript.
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

## Staying responsive

Laying out and painting a page can take seconds under Ruffle. Done in one go, that
freezes the player, and in a browser the whole tab. So the engine works in slices:

- **Engine** (`flash.rs`, in the patch): every 64 memory allocations it looks at the
  clock. Once 40 ms have passed it calls the host's `yield_now`, which suspends it.
- **Asyncify** (Binaryen, a step in `build.sh`) makes that suspension possible. The glue
  unwinds the engine's stack into a buffer there and returns to the player. On the next
  frame it rewinds into the same point, and the work carries on.
- **Input** that arrives while a render is suspended (clicks, keys, finished fetches,
  navigation) is queued and handled when the render finishes. The URL bar and scrolling
  are Flash's own, so they stay live.
- **Copying** a finished page into the bitmap takes 200 rows per frame, so the page
  appears top-down.

What it costs: the SWF grows from 6.4 MB to 9.6 MB, and a page takes about twice as long
to finish. With 31 KB of text, tables and lists, Ruffle desktop went from freezes of
4.6–7 s per page to frames every 80–100 ms, with an occasional pause of 0.2–0.4 s inside
layout or paint code that doesn't allocate. The first page after startup still pauses
for up to a second or so, while Ruffle prepares the engine's code on first use.

## Embedding

Another movie can load `tinybrowser.swf` and show it at 800x600:

- Loaded without a stage (off the display list), it starts when it is added to one.
- Set `content.fetchLoader` to a class with `URLLoader`'s interface (`dataFormat`,
  `load`, `data`, and the `httpStatus`, `complete` and `ioError` events) to fetch its
  pages another way. [Flash OS](https://github.com/RoyWiggins/flash_os) does this on
  funkernel, where `localhost` is the Linux running in the same player.
- `?url=` on the SWF's URL is the first page.
