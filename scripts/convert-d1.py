"""Converts LiquidAI/d1-2B to Core ML for TinyFind's described search. Run once, on your Mac:

    uv run --with torch --with torchvision --with transformers==5.23.0 --with coremltools==9.0 --with safetensors scripts/convert-d1.py [--bits 8|4|16]

Writes ~/Library/Application Support/TinyFind/models/d1-2b/ with D1.mlpackage and tokenizer.json. The weights are
8-bit by default (about 2 GB). The model maps the token ids of one d1 prompt, padded to one of BUCKETS, and their
count to the logits at the last real token, the answer slot d1's system_one reads for a single "choice" question. Only that path is written out here, with plain ops:
for one question over a text state, d1's full-attention layers read every token both ways, its sliding-window layers
read the 256 tokens up to each one, and its convolution layers the 7 up to each one.
"""
import os
import shutil
import sys

import coremltools as ct
import numpy as np
import torch
import torch.nn.functional as F
from huggingface_hub import snapshot_download
from transformers import AutoModel

REPO, REVISION = "LiquidAI/d1-2B", "8d1a2371d74692795ed438fef5c425f2978c80f0"
OUT = os.path.expanduser("~/Library/Application Support/TinyFind/models/d1-2b")
WINDOW = 256
BUCKETS = [512, 1024, 1536, 2048, 2560, 3072, 4096]  # prompts are padded to one of these: Core ML keeps buffers for every length it sees
MAX_TOKENS = BUCKETS[-1]
FLOAT16_OPS = {"linear", "matmul", "conv", "gather"}  # the rest runs in float32, which long prompts need


def rms_norm(weight, x):
    return weight * (x * torch.rsqrt(x.pow(2).mean(-1, keepdim=True) + 1e-5))


def rotate_half(x):
    return torch.cat((-x[..., 64:], x[..., :64]), dim=-1)


def rotary_table(theta, rotated):
    """cos and sin for every position, computed in float32 here: Core ML runs the model in float16, which cannot
    hold positions past 2048. LFM3's partial RoPE keeps the full head's frequency progression and leaves the tail
    unrotated."""
    rotating = 1.0 / (theta ** (torch.arange(0, rotated, 2, dtype=torch.float) / 128))
    angles = torch.arange(MAX_TOKENS, dtype=torch.float)[:, None] * torch.cat((rotating, torch.zeros(64 - rotated // 2)))
    angles = torch.cat((angles, angles), dim=-1)
    return angles.cos(), angles.sin()


class D1(torch.nn.Module):
    def __init__(self, folder):
        super().__init__()
        self.lm = AutoModel.from_pretrained(folder, trust_remote_code=True, dtype=torch.float32).model.language_model.eval()
        self.layer_types = self.lm.config.layer_types
        self.rotary = {"full_attention": rotary_table(1e6, 64), "sliding_attention": rotary_table(1e4, 128)}

    def attention(self, attn, h, cos, sin, mask):
        q = rms_norm(attn.q_norm.weight, attn.q_proj(h).reshape(1, -1, 16, 128)).transpose(1, 2)
        k = rms_norm(attn.k_norm.weight, attn.k_proj(h).reshape(1, -1, 4, 128)).transpose(1, 2)
        v = attn.v_proj(h).reshape(1, -1, 4, 128).transpose(1, 2)
        q, k = q * cos + rotate_half(q) * sin, k * cos + rotate_half(k) * sin
        q = q.reshape(1, 4, 4, -1, 128)  # each 4 query heads share one key/value head
        scores = q @ k[:, :, None].transpose(3, 4) * 128 ** -0.5
        scores = scores + mask
        out = (torch.softmax(scores, dim=-1) @ v[:, :, None]).reshape(1, 16, -1, 128).transpose(1, 2)
        gate = torch.sigmoid(attn.gate_proj(h))[..., None]
        return attn.o_proj((out * gate).reshape(1, -1, 2048))

    def short_conv(self, conv, h):
        b, c, x = conv.in_proj(h).transpose(-1, -2).chunk(3, dim=-2)
        y = F.conv1d(b * x, conv.conv.weight, padding=6, groups=2048)[..., : h.shape[1]]
        return conv.out_proj((c * y).transpose(-1, -2))

    def forward(self, input_ids, count):
        lm = self.lm
        x = lm.embed_tokens(input_ids)
        length = input_ids.shape[1]
        rope = {kind: (cos[:length], sin[:length]) for kind, (cos, sin) in self.rotary.items()}
        positions = torch.cumsum(torch.ones_like(input_ids), dim=1)
        query, key = positions[0][:, None], positions[0][None, :]
        sliding = torch.where((key <= query) & (key > query - WINDOW), 0.0, -1e4).to(x.dtype)[None, None, None]
        padding = torch.where(key > count, -1e4, 0.0).to(x.dtype)[None, None, None]
        for layer, kind in zip(lm.layers, self.layer_types):
            h = rms_norm(layer.operator_norm.weight, x)
            if kind == "conv":
                h = self.short_conv(layer.conv, h)
            else:
                h = self.attention(layer.self_attn, h, *rope[kind], sliding if kind == "sliding_attention" else padding)
            x = x + rms_norm(layer.post_operator_norm.weight, h)
            ff = layer.feed_forward
            h = rms_norm(layer.ffn_norm.weight, x)
            x = x + rms_norm(layer.post_ffn_norm.weight, ff.w2(F.silu(ff.w1(h)) * ff.w3(h)))
        last = rms_norm(lm.embedding_norm.weight, x[0].index_select(0, count - 1))
        return last @ lm.embed_tokens.weight.T


def quantized(mlmodel, bits):
    from coremltools.optimize import coreml as optimize

    if bits == 8:
        op = optimize.OpLinearQuantizerConfig(mode="linear_symmetric", dtype="int8", granularity="per_channel")
    else:
        op = optimize.OpLinearQuantizerConfig(mode="linear_symmetric", dtype="int4", granularity="per_block", block_size=32)
    return optimize.linear_quantize_weights(mlmodel, optimize.OptimizationConfig(global_config=op))


def converted(folder):
    model = D1(folder).eval()
    with torch.no_grad():
        traced = torch.jit.trace(model, (torch.ones((1, 300), dtype=torch.int32), torch.tensor([280], dtype=torch.int32)))
    lengths = ct.EnumeratedShapes(shapes=[[1, n] for n in BUCKETS], default=[1, BUCKETS[0]])
    return ct.convert(
        traced,
        inputs=[ct.TensorType("input_ids", shape=lengths, dtype=np.int32), ct.TensorType("count", shape=(1,), dtype=np.int32)],
        outputs=[ct.TensorType("logits", dtype=np.float32)],
        compute_precision=ct.transform.FP16ComputePrecision(op_selector=lambda op: op.op_type in FLOAT16_OPS),
        minimum_deployment_target=ct.target.macOS15,  # quantized weights run on the GPU without unpacking
    )


def main():
    bits = int(sys.argv[sys.argv.index("--bits") + 1]) if "--bits" in sys.argv else 8
    out = sys.argv[sys.argv.index("--out") + 1] if "--out" in sys.argv else OUT
    folder = snapshot_download(REPO, revision=REVISION)
    mlmodel = converted(folder)
    if bits != 16:
        mlmodel = quantized(mlmodel, bits)
    os.makedirs(out, exist_ok=True)
    shutil.rmtree(f"{out}/D1.mlpackage", ignore_errors=True)
    shutil.rmtree(f"{out}/D1.mlmodelc", ignore_errors=True)
    mlmodel.save(f"{out}/D1.mlpackage")
    if os.path.exists(f"{out}/tokenizer.json"):
        os.remove(f"{out}/tokenizer.json")  # copied read-only from the Hugging Face cache
    shutil.copy(f"{folder}/tokenizer.json", f"{out}/tokenizer.json")
    print("Saved", out)


if __name__ == "__main__":
    main()
