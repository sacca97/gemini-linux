# LFM3-1.7B Dedicated GPU + DSP Engine Plan (Snapdragon 820 / Mi 5)

Plan for running **LiquidAI/LFM3-1.7B** (`Q4_0`, ~1.0 GB weights) directly on the Xiaomi Mi 5 (MSM8996 / Snapdragon 820, postmarketOS Linux `6.19.5`) using dedicated **Adreno 530 (Freedreno GLES 3.1 Compute)** and **Hexagon 680 (FastRPC / HVX)** backends—skipping a throwaway CPU reference engine.

## Design Principles

1. **No CPU reference engine:** Validate numerical correctness by diffing intermediate activations and logits against host-side `llama.cpp` dumps rather than maintaining a separate CPU forward pass.
2. **Full-GPU token decode (zero mid-pass syncs):** Keep the entire 24-layer forward pass on the Adreno 530 in a single command stream per token. Mid-pass CPU↔GPU round-trips (e.g., running attention on Kryo) cause pipeline flushes that wipe out the GPU bandwidth advantage.
3. **Memory-safe streaming upload:** On a 3–4 GB phone, never hold both the raw 1 GB GGUF and repacked GPU buffers in RAM at once. Stream-repack tensor by tensor and release file pages with `madvise(..., MADV_DONTNEED)`.
4. **Hexagon 680 as a dedicated co-processor:** MSM8996 exposes HVX v60 on the ADSP (no separate CDSP). Use FastRPC + `dma-buf` for zero-copy offload of `INT8`/`Q8_0` conv/prefill kernels and low-thermal execution.

---

## Phase 0: On-Device Hardware & Driver Verification

Run on the Mi 5 over SSH before writing engine code:

```sh
# 1. GPU / Freedreno GLES 3.1 compute
ls -l /dev/dri/
eglinfo -B   # or es2_info — confirm FD530 and OpenGL ES 3.1+

# 2. Hexagon 680 / FastRPC / remoteproc
ls -l /dev/fastrpc-* /sys/class/remoteproc/
cat /sys/class/remoteproc/remoteproc*/name /sys/class/remoteproc/remoteproc*/state

# 3. RAM, thermals, governors
free -h
cat /sys/devices/system/cpu/cpu*/cpufreq/scaling_governor
```

Also query and record these GLES 3.1 limits via a tiny probe binary:
- `GL_MAX_SHADER_STORAGE_BLOCK_SIZE` (determines per-tensor vs. per-layer SSBO partitioning)
- `GL_MAX_COMPUTE_WORK_GROUP_INVOCATIONS`
- `GL_MAX_COMPUTE_SHARED_MEMORY_SIZE` (for tree reductions in GEMV/attention)

---

## Phase 1: Headless EGL Compute Harness & Streaming GGUF Loader

1. **Headless EGL context:** Initialize an offscreen EGL context on `/dev/dri/renderD128` (`EGL_PLATFORM_SURFACELESS_MESA` or GBM), requiring no X11/Wayland.
2. **GGUF parser + SoA repacking:**
   - A GGUF `Q4_0` block is **18 bytes** (`2B fp16 scale + 16B quants`), which is not 4-byte aligned for GLES 3.1 `std430` SSBOs.
   - Repack weights at load time into **Structure-of-Arrays (SoA)**:
     - `scales`: packed `uint`s (two `fp16` scales per `uint`, unpacked via `unpackHalf2x16()`).
     - `quants`: `uvec4`-aligned 4-bit nibbles for coalesced 128-bit reads.
   - Upload per-tensor/per-layer SSBOs via `glMapBufferRange` (`GL_MAP_WRITE_BIT | GL_MAP_INVALIDATE_BUFFER_BIT`) to avoid driver staging copies, and call `madvise(..., MADV_DONTNEED)` on the `mmap`'d GGUF pages as each tensor finishes uploading.
3. **Minimal tokenizer & ChatML framing:** Implement BPE encode/decode and ChatML (`<|im_start|>...`) with `enable_thinking=False` support on the host/CPU side (negligible runtime).

---

## Phase 2: Full-GPU LFM3-1.7B Pipeline (Adreno 530)

Target: saturate the practical LPDDR4 bandwidth ceiling (~15–20 GB/s sustained out of 29.8 GB/s peak → **~10–15 tok/s** decode).

1. **`q4_0_gemv.comp` (~80–90% of decode time):**
   - Coalesced `uvec4` weight loads + `unpackHalf2x16()` scale unpacking.
   - Keep dot-product accumulators and shared-memory tree reductions in **`highp float` (FP32)** to prevent overflow/precision loss over `K = 2048+`; use `mediump` only where safe for register pressure.
   - Tune `local_size_x` (64 / 128) for Adreno 530 wave occupancy.
2. **`gated_short_conv.comp` (13 of 24 layers):**
   - Fuse gate multiplication, ring-buffer state update, and short 1D convolution into a single dispatch.
3. **`attention.comp` (5 sliding-window + 6 global layers):**
   - GPU-side RoPE, KV-cache append, scaled dot-product attention, and output projection.
   - Cap global-attention KV cache to `4096` (configurable up to `8192`) to stay comfortably within 3–4 GB RAM.
4. **`rmsnorm_silu.comp` / `swiglu.comp`:**
   - Fused elementwise kernels operating on persistent ping-pong activation SSBOs.
5. **Command batching:**
   - Dispatch all 24 layers + final LM head in one command stream per token; read back only the final logits (or GPU-side argmax/top-k) to CPU.
6. **Verification:**
   - Compare layer-0, mid-layer, and final logits against host `llama.cpp` reference dumps (cosine similarity > 0.999).

---

## Phase 3: Hexagon 680 HVX Backend (FastRPC)

Build once the Adreno 530 path is verified and Phase 0 confirms `/dev/fastrpc-*` and ADSP remoteproc are up.

1. **Toolchain & skeleton:**
   - Cross-compile HVX v60 (128-byte vector) kernels with `clang --target=hexagon-unknown-none-elf -mv60 -mhvx`.
   - Stand up a minimal FastRPC invoke harness using Linux `/dev/fastrpc-adsp` and `dma-buf` shared buffers (zero-copy between CPU, Adreno, and Hexagon).
2. **Target workloads for HVX:**
   - `INT8`/`Q8_0` `gated_short_conv` layers and/or prompt-prefill GEMM tiles where HVX's 128B integer MACs excel at much lower power/heat than the GPU.
3. **Heterogeneous scheduling:**
   - Allow routing selected layers or prefill stages to Hexagon 680 while Adreno 530 handles bandwidth-bound `Q4_0` decode, or running a low-thermal DSP-heavy profile.

---

## Phase 4: Optimization & Thermal Profiling

- **Prefill acceleration:** Add a tiled `q4_0_gemm.comp` (batch `M > 1`) on Adreno 530 so prompt processing isn't bottlenecked by GEMV.
- **Thermals & power:** Benchmark sustained generation under `battery-mode bypass` while monitoring `/sys/class/thermal/` so sustained runs stay well below the Mi 5 `thermal-guard` thresholds (55 °C battery / 95 °C CPU).
