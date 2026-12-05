"""Converts LiquidAI/LFM2.5-ColBERT-350M to Core ML for TinyFind's described search. Run once, on your Mac:

    uv run --with torch --with transformers --with coremltools --with safetensors scripts/convert-colbert.py

Writes ~/Library/Application Support/TinyFind/models/lfm2.5-colbert/ with ColBERT.mlpackage and tokenizer.json.
The model maps token ids and a key mask to one unit 128-d vector per token, like sentence-transformers'
MultiVectorEncoder before it drops skipped tokens. The forward pass is written out here with plain ops so it traces:
the model's own code builds masks and caches in ways Core ML cannot convert.
"""
import os
import shutil
import sys

import coremltools as ct
import numpy as np
import torch
import torch.nn.functional as F
from huggingface_hub import snapshot_download
from safetensors.torch import load_file
from transformers import AutoModel

REPO, REVISION = "LiquidAI/LFM2.5-ColBERT-350M", "9772bdf797255d8693b83e84aa98e9b2d36dd0be"
OUT = os.path.expanduser("~/Library/Application Support/TinyFind/models/lfm2.5-colbert")


def rms_norm(norm, x):
    return norm.weight * (x * torch.rsqrt(x.pow(2).mean(-1, keepdim=True) + norm.variance_epsilon))


def rotate_half(x):
    return torch.cat((-x[..., 32:], x[..., :32]), dim=-1)


class ColBERT(torch.nn.Module):
    """LFM2 with bidirectional attention and a centered short conv (as in the repo's modeling_lfm2_bidirectional.py),
    then the 1024 -> 128 projection and L2 normalization."""

    def __init__(self, folder):
        super().__init__()
        self.backbone = AutoModel.from_pretrained(folder, trust_remote_code=True, dtype=torch.float32).eval()
        self.dense = torch.nn.Linear(1024, 128, bias=False)
        self.dense.weight.data = load_file(f"{folder}/1_Dense/model.safetensors")["linear.weight"].float()

    def attention(self, attn, h, cos, sin, key_mask):
        q = rms_norm(attn.q_layernorm, attn.q_proj(h).reshape(1, -1, 16, 64)).transpose(1, 2)
        k = rms_norm(attn.k_layernorm, attn.k_proj(h).reshape(1, -1, 8, 64)).transpose(1, 2)
        v = attn.v_proj(h).reshape(1, -1, 8, 64).transpose(1, 2)
        q, k = q * cos + rotate_half(q) * sin, k * cos + rotate_half(k) * sin
        q = q.reshape(1, 8, 2, -1, 64)  # each pair of query heads shares one key/value head
        k, v = k[:, :, None], v[:, :, None]
        weights = torch.softmax(q @ k.transpose(3, 4) * attn.scaling + key_mask[:, None], dim=-1)
        return attn.out_proj((weights @ v).reshape(1, 16, -1, 64).transpose(1, 2).reshape(1, -1, 1024))

    def short_conv(self, conv, h):
        b, c, x = conv.in_proj(h).transpose(-1, -2).chunk(3, dim=-2)
        y = c * F.conv1d(b * x, conv.conv.weight, padding=1, groups=1024)
        return conv.out_proj(y.transpose(-1, -2))

    def forward(self, input_ids, attention_mask):
        model = self.backbone
        x = model.embed_tokens(input_ids)
        positions = torch.cumsum(torch.ones_like(input_ids, dtype=torch.float32), dim=1) - 1
        freqs = positions[..., None] * model.rotary_emb.inv_freq
        angles = torch.cat((freqs, freqs), dim=-1)[:, None]
        cos, sin = angles.cos(), angles.sin()
        key_mask = ((1 - attention_mask.float()) * -1e9)[:, None, None, :]
        for layer in model.layers:
            h = rms_norm(layer.operator_norm, x)
            if layer.is_attention_layer:
                x = x + self.attention(layer.self_attn, h, cos, sin, key_mask)
            else:
                x = x + self.short_conv(layer.conv, h)
            ff = layer.feed_forward
            h = rms_norm(layer.ffn_norm, x)
            x = x + ff.w2(F.silu(ff.w1(h)) * ff.w3(h))
        x = rms_norm(model.embedding_norm, x)
        return F.normalize(self.dense(x), p=2, dim=-1)


def main():
    folder = snapshot_download(REPO, revision=REVISION)
    model = ColBERT(folder).eval()
    ids = torch.ones((1, 64), dtype=torch.int32)
    mask = torch.ones((1, 64), dtype=torch.int32)
    with torch.no_grad():
        traced = torch.jit.trace(model, (ids, mask))
    length = ct.RangeDim(lower_bound=1, upper_bound=512, default=64)
    mlmodel = ct.convert(
        traced,
        inputs=[ct.TensorType("input_ids", shape=(1, length), dtype=np.int32),
                ct.TensorType("attention_mask", shape=(1, length), dtype=np.int32)],
        outputs=[ct.TensorType("vectors", dtype=np.float32)],
        minimum_deployment_target=ct.target.macOS14,
    )
    os.makedirs(OUT, exist_ok=True)
    shutil.rmtree(f"{OUT}/ColBERT.mlpackage", ignore_errors=True)
    mlmodel.save(f"{OUT}/ColBERT.mlpackage")
    shutil.copy(f"{folder}/tokenizer.json", f"{OUT}/tokenizer.json")
    print("Saved", OUT)


if __name__ == "__main__" and "--check" not in sys.argv:
    main()
