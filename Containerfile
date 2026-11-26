# Containerfile — the Osier project's build/test toolchain on Arch Linux.
#
# WHY THIS EXISTS: the CNC container was recreated on 2026-11-25 and every tool
# below had been installed ad hoc; nothing in the image remembered them.  This is
# the recipe, in the order that was measured to work (pacman -> the elm release
# binary -> elan + the Lean toolchain the tree pins).  Rebuild with:
#
#   podman build -t osier-toolchain -f Containerfile .
#
# and run it with the workspace bind-mounted at /workspace.  The workspace itself
# is NOT in the image: /workspace is a bind mount here, and everything the tree
# builds is either gitignored or per-checkout (see NOTES at the bottom).
#
# What each tool is for:
#   node          osier-compiler/run.js (the single-fixture CLI) and node test-run.js
#   elm 0.19.2    the compiler bundles — ONLY through tools/elm-make-expanded.sh
#                 (ELM_HOME=osier-compiler/.elm-cache, ELM_BIN=elm); a bare
#                 `elm make` fails since A1b (`let*` in src/Type/Infer.elm)
#   cc, make      vendor/qbe (tools/qbe-build.sh), every fixture binary (qbe-mk.sh)
#   lake (Lean)   lean/ (lean/lakefile.lean: RowGadtLib, MidcvalLib, midcval);
#                 the toolchain is lean/lean-toolchain = leanprover/lean4:v4.34.1
#   python3       tools/osier-numbers.sh, tools/selfhost-audit.sh, the midgc probes
#   patch         replaying a diff between worktrees (was MISSING before: a worker
#                 had to write its own applier)
#   podman        the container-driving gates (tools/gate-all.sh, lifecycle-check.sh)
#   poppler       pdftotext for tools/make-paper-pdf.sh
#   git ripgrep jq which   the basics the agent tools assume

FROM archlinux:base

# --- system packages (a full -Syu first: never a partial upgrade) -----------------
RUN pacman -Syu --noconfirm --needed --noprogressbar \
      base-devel nodejs python patch poppler podman git ripgrep jq which \
      binaryen wabt \
 && pacman -Scc --noconfirm
# binaryen = wasm2js (the no-WebAssembly fallback sidecar, tools/wasm/wasm-fallback.sh);
# wabt = wasm2wat (the same module as text, for diffing the Mid->wasm backend's output).

# --- elm 0.19.2: the release binary, not a distro package --------------------------
# The archive's contents are verified by the sha256 of the UNZIPPED binary
# (measured 2026-11-25: c4db5a7ef59fc582a1df29c16383520015e9cefb0802e6eb49955e49211d7948).
RUN curl -sSL -o /tmp/elm.gz \
      https://github.com/elm/compiler/releases/download/0.19.2/elm-0.19.2-linux-x64.gz \
 && gunzip -f /tmp/elm.gz \
 && echo "c4db5a7ef59fc582a1df29c16383520015e9cefb0802e6eb49955e49211d7948  /tmp/elm" | sha256sum -c - \
 && install -m 0755 /tmp/elm /usr/local/bin/elm \
 && rm -f /tmp/elm \
 && elm --version | grep -qx 0.19.2

# --- Lean: elan into a HOME-independent location, then the pinned toolchain -------
# ELAN_HOME is set so the toolchain lands in the image, not in a user's home that a
# recreated container may not have.  Keep the version in step with lean/lean-toolchain.
ENV ELAN_HOME=/opt/elan
RUN curl -sSfL https://elan.lean-lang.org/elan-init.sh | sh -s -- -y --default-toolchain none \
 && for b in elan lake lean leanc leanchecker; do ln -sf /opt/elan/bin/$b /usr/local/bin/$b; done \
 && mkdir -p /tmp/leanprobe && echo "leanprover/lean4:v4.34.1" > /tmp/leanprobe/lean-toolchain \
 && cd /tmp/leanprobe && lake --version && rm -rf /tmp/leanprobe

# NOTES (per checkout, never in the image):
#   * vendor/qbe/qbe is a build product: `tools/qbe-build.sh` (cc + make) once per checkout.
#   * osier-compiler/compiler.js and test-compiler.js are gitignored; rebuild them through
#     the seam:  cd osier-compiler && ELM_HOME="$PWD/.elm-cache" ELM_BIN=elm \
#                  ../tools/elm-make-expanded.sh make . src/TestMain.elm test-compiler.js
#                (and src/Main.elm compiler.js) — expect `node test-run.js` green.
#   * tools/bootstrap/compiler.ssa is NOT tracked any more (065d34b): a fresh checkout has
#     no seed; `tools/qbe-bootstrap.sh --freeze` writes one locally; --verify costs ~58 min.
#   * elm rewrites osier-compiler/.elm-cache/0.19.2/packages/registry.dat on every build —
#     pre-existing dirt, leave it unstaged.
