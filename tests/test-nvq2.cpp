// NVQ2 experts through ggml_mul_mat_id on the CPU, against a plain decode written from the format's description
// (block_nvq2 in ggml-common.h) and float dot products. Random weights, so no model is needed.
#define GGML_COMMON_DECL_CPP
#include "../ggml/src/ggml-common.h"
#include "ggml.h"
#include "ggml-cpu.h"

#include <cmath>
#include <cstdio>
#include <random>
#include <vector>

int main() {
    const int n_in = 512, n_out = 40, n_expert = 5, n_used = 2;
    std::mt19937 rng(142);
    std::uniform_real_distribution<float> uni(-1.0f, 1.0f);
    bool ok = true;

    for (const int n_tokens : { 1, 16, 37 }) {          // one row, a full batch of rows, several batches and a rest
        for (const int n_threads : { 1, 4 }) {
            ggml_init_params ip = { 16u*1024*1024, nullptr, false };
            ggml_context * ctx = ggml_init(ip);

            ggml_tensor * as    = ggml_new_tensor_3d(ctx, GGML_TYPE_NVQ2, n_in, n_out, n_expert);
            ggml_tensor * books = ggml_new_tensor_2d(ctx, GGML_TYPE_I8, 512, n_expert);
            ggml_tensor * b     = ggml_new_tensor_3d(ctx, GGML_TYPE_F32, n_in, n_used, n_tokens);
            ggml_tensor * ids   = ggml_new_tensor_2d(ctx, GGML_TYPE_I32, n_used, n_tokens);

            for (int i = 0; i < 512*n_expert; i++) ((int8_t *) books->data)[i] = (int8_t) ((int) (rng() % 255) - 127);
            for (int i = 0; i < n_in*n_used*n_tokens; i++) ((float *) b->data)[i] = uni(rng);
            for (int t = 0; t < n_tokens; t++) {
                const int e = rng() % n_expert;
                ((int32_t *) ids->data)[t*n_used]     = e;
                ((int32_t *) ids->data)[t*n_used + 1] = (e + 1 + rng() % (n_expert - 1)) % n_expert;
            }

            std::vector<float> w((size_t) n_in*n_out*n_expert);
            block_nvq2 * blk = (block_nvq2 *) as->data;
            for (int ib = 0; ib < n_in/QK_NVQ2*n_out*n_expert; ib++) {
                const float d = 0.001f*(1 + rng() % 9);
                blk[ib].d = ggml_fp32_to_fp16(d);
                for (auto & m : blk[ib].meta) m = (uint8_t) rng();
                for (auto & q : blk[ib].qs)   q = (uint8_t) rng();
                const int8_t * eb = (const int8_t *) books->data + ib/(n_in/QK_NVQ2*n_out)*512;
                for (int c = 0; c < 4; c++) {
                    const int8_t * c0 = eb + (blk[ib].meta[c] >> 4)*32, * c1 = c0 + 16;
                    const float    ds = ggml_fp16_to_fp32(blk[ib].d)*(1 + (blk[ib].meta[c] & 15));
                    float * o = w.data() + (size_t) ib*QK_NVQ2 + 64*c;
                    for (int j = 0; j < 16; j++) {
                        const int lo = blk[ib].qs[16*c + j] & 15, hi = blk[ib].qs[16*c + j] >> 4;
                        o[j] = ds*c0[lo]; o[16 + j] = ds*c1[lo]; o[32 + j] = ds*c0[hi]; o[48 + j] = ds*c1[hi];
                    }
                }
            }

            ggml_tensor * out = ggml_mul_mat_id_ext(ctx, as, b, ids, books, nullptr);
            ggml_cgraph * gf  = ggml_new_graph(ctx);
            ggml_build_forward_expand(gf, out);
            ggml_graph_compute_with_ctx(ctx, gf, n_threads);

            double err = 0, ref = 0;
            for (int t = 0; t < n_tokens; t++) for (int u = 0; u < n_used; u++) {
                const int     e = ((int32_t *) ids->data)[t*n_used + u];
                const float * x = (float *) b->data + (size_t) (t*n_used + u)*n_in;
                for (int r = 0; r < n_out; r++) {
                    double want = 0;
                    for (int i = 0; i < n_in; i++) want += (double) w[((size_t) e*n_out + r)*n_in + i]*x[i];
                    const double got = ((float *) out->data)[((size_t) t*n_used + u)*n_out + r];
                    err += (got - want)*(got - want);
                    ref += want*want;
                }
            }
            const double nmse = err/ref; // the activations are rounded to 8 bits, which costs about 2e-5
            const bool   pass = std::isfinite(nmse) && ref > 0 && nmse < 2e-4;
            printf("nvq2 mul_mat_id: %2d tokens, %d threads: nmse %.2e %s\n", n_tokens, n_threads, nmse, pass ? "ok" : "FAILED");
            ok = ok && pass;
            ggml_free(ctx);
        }
    }
    return ok ? 0 : 1;
}
