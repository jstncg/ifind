"""Makes Meaning.mlpackage and words.txt from the model that train.py made. Only for a new model: the app downloads the finished one.
uv venv v -p 3.11 && uv pip install -p v "torch==2.7.0" "transformers<5" "coremltools>=8.3" "numpy<2.4"; v/bin/python convert.py MODEL_DIR OUT_DIR
Then: ditto -c -k --keepParent OUT_DIR/Meaning.mlpackage Meaning.mlpackage.zip, put it in a new release and its shasum -a 256 in build.sh."""
import sys, os, numpy as np, torch, coremltools as ct, coremltools.optimize.coreml as cto
from train import load
F = torch.nn.functional
ROWS, LENGTH, TEXTS = 4, 64, 8  # as in Meaning.swift: rows at once, pieces in a row, texts in a row
name, out = sys.argv[1], sys.argv[2]
model = load(name).cpu().eval(); tok, model = model.tok, model.m

# The same network, in the form the Neural Engine is fast with: 768 channels, and a convolution of width 1 for each matrix.
def dense(f, x): return F.conv2d(x, f.weight[:, :, None, None], f.bias)
def norm(f, x):
    x = x - x.mean(1, keepdim=True)
    return x * torch.rsqrt((x * x).mean(1, keepdim=True) + f.eps) * f.weight[:, None, None] + f.bias[:, None, None]

class Meaning(torch.nn.Module):
    """ids: the pieces, 1 where there is none. at: the place of each piece in its text. part[row, text, piece]: 1 where the piece belongs to that text of the row."""
    def __init__(self):
        super().__init__(); self.m = model
        self.register_buffer("far", model.encoder.compute_position_bias(torch.zeros(1, LENGTH, 768)).detach())
    def forward(self, ids, at, part):
        e = self.m.embeddings; x = e.LayerNorm(e.word_embeddings(ids) + e.position_embeddings(at + 2)).transpose(1, 2).unsqueeze(2)
        # A piece sees only its own text. 1e4, not the smallest number there is: in 16 bit that is minus infinity, and times zero it is no number at all.
        see = self.far + (1.0 - part.transpose(1, 2) @ part).unsqueeze(1) * -1e4
        for l in self.m.encoder.layer:
            a = l.attention.attn; q, k, v = (dense(f, x).view(ROWS, 12, 64, LENGTH) for f in (a.q, a.k, a.v))
            w = torch.softmax(q.transpose(2, 3) @ k / 8 + see, dim=-1)
            x = norm(l.attention.LayerNorm, dense(a.o, (v @ w.transpose(2, 3)).reshape(ROWS, 768, 1, LENGTH)) + x)
            x = norm(l.output.LayerNorm, dense(l.output.dense, F.gelu(dense(l.intermediate.dense, x))) + x)
        v = part @ x.squeeze(2).transpose(1, 2)  # the sum points where the mean does
        return v / torch.sqrt((v * v).sum(-1, keepdim=True) + 1e-9)  # length 1, so a multiplication is the likeness

def packed(texts):
    """The texts in the first row, one after the other."""
    ids, at, part = np.ones((ROWS, LENGTH), np.int32), np.zeros((ROWS, LENGTH), np.int32), np.zeros((ROWS, TEXTS, LENGTH), np.float32); x = 0
    for t, text in enumerate(texts):
        cut = tok(text)["input_ids"]; n = len(cut); ids[0, x:x + n] = cut; at[0, x:x + n] = range(n); part[0, t, x:x + n] = 1; x += n
    return {"ids": ids, "at": at, "part": part}

texts = ("who got fired", "they let him go on friday, he's packing up his desk", "u up?", "la mesa está lista \u7b11"); example = packed(texts)
ml = ct.convert(torch.jit.trace(Meaning().eval(), tuple(map(torch.tensor, example.values()))), inputs=[ct.TensorType(name=k, shape=v.shape, dtype=v.dtype.type) for k, v in example.items()],
                outputs=[ct.TensorType(name="v", dtype=np.float32)], minimum_deployment_target=ct.target.macOS15, compute_precision=ct.precision.FLOAT16)
# 6 bit: a table of 64 values for each 16 channels of a layer, and one table for all the words. 81 MB where 8 bit take 97. 4 bit take 57, but then more texts seem near that are not.
words = [n for n, w in cto.get_weights_metadata(ml, weight_threshold=2048).items() if w.val.ndim == 2 and w.val.shape[0] > 20000]
ml = cto.palettize_weights(ml, cto.OptimizationConfig(global_config=cto.OpPalettizerConfig(mode="kmeans", nbits=6, granularity="per_grouped_channel", group_size=16, weight_threshold=2048),
                                                      op_name_configs={n: cto.OpPalettizerConfig(mode="kmeans", nbits=6, weight_threshold=2048) for n in words}))
ml.short_description = f"all-mpnet-base-v2 (sentence-transformers, Apache License 2.0), trained for iFind by mac/model/train.py. 6 bit, {ROWS} rows of {LENGTH} pieces with up to {TEXTS} texts each to 768 numbers a text."
os.makedirs(out, exist_ok=True); ml.save(f"{out}/Meaning.mlpackage")
tok.save_vocabulary(out); os.replace(f"{out}/vocab.txt", f"{out}/words.txt")
found = ml.predict(example)["v"][0]
for text, v in zip(texts, found):
    one = tok(text, return_tensors="pt")
    with torch.no_grad(): w = model(**one).last_hidden_state.mean(1).numpy()[0]
    print("likeness to the original", round(float(v @ w / np.linalg.norm(w)), 4), text)
print({k: tok.convert_tokens_to_ids(k) for k in ("<s>", "</s>", "<pad>", "<unk>", "[UNK]", "the")}, tok("who got fired??")["input_ids"], tok("\u7b11 xqzzkw").input_ids)
