"""Teaches all-mpnet-base-v2 what iFind needs: a few words as one types them in a search field, and the text that answers them without saying them.
Usage: v/bin/python train.py OUT_DIR [options] (the same Python as convert.py). OUT_DIR/SHARE is a model for convert.py.
A block of pairs.txt is one topic: texts with their questions, and "- " texts that answer none of them. The others of a block are the hard wrong answers."""
import argparse, hashlib, json, math, os, random, time, numpy as np, torch, torch.nn.functional as F
from transformers import AutoModel, AutoTokenizer

BASE = "sentence-transformers/all-mpnet-base-v2"
DEV = "mps" if torch.backends.mps.is_available() else "cpu"

def blocks(paths):
    out = []
    for p in paths:
        for b in ("\n" + open(p, encoding="utf-8").read()).split("\n#")[1:]:
            topic, *lines = [l.strip() for l in b.strip().splitlines()]
            pairs, traps = [], []
            for l in lines:
                if l.startswith("- "): traps.append(l[2:].strip())
                elif "|" in l:
                    t, *q = [x.strip() for x in l.split("|")]
                    if t and any(q): pairs.append((t, [x.lower() for x in q if x]))
            if pairs: out.append((topic, pairs, traps))
    return out

class Encoder(torch.nn.Module):
    def __init__(self, name=BASE):
        super().__init__(); self.tok = AutoTokenizer.from_pretrained(name); self.m = AutoModel.from_pretrained(name, add_pooling_layer=False)
    def forward(self, texts, length=0):
        b = self.tok(texts, padding="max_length" if length else True, truncation=True, max_length=length or 64, pad_to_multiple_of=None if length else 8, return_tensors="pt").to(self.m.device)
        v = self.m(**b).last_hidden_state; mask = b["attention_mask"].unsqueeze(-1).to(v.dtype)
        return F.normalize((v * mask).sum(1) / mask.sum(1), dim=-1)
    def shaped(self, texts, *shapes):
        """A batch in a few fixed shapes, the short texts apart from the long ones: less padding, and the GPU keeps a program, and memory, for each new shape. shapes: eighths of the batch, and their length."""
        order = sorted(range(len(texts)), key=[len(x) for x in self.tok(texts)["input_ids"]].__getitem__); out, at = [], 0
        for part, length in shapes: some = order[at:at + len(texts) * part // 8]; at += len(some); out.append(self([texts[i] for i in some], length))
        return torch.cat(out)[torch.tensor(np.argsort(order), device=out[0].device)]
    @torch.no_grad()
    def all(self, texts, size=128):
        self.eval(); order = sorted(range(len(texts)), key=lambda i: len(texts[i])); out = [None] * len(texts)
        for i in range(0, len(order), size):
            part = order[i:i + size]
            for j, v in zip(part, self([texts[k] for k in part]).float().cpu().numpy()): out[j] = v
        return np.stack(out)

def slip(q, rng):
    """A typing mistake, or a last word that is not finished: the question must keep its meaning."""
    words = q.split(); long = [i for i, w in enumerate(words) if len(w) > 4]
    if not long: return q
    i = rng.choice(long); w = words[i]; k = rng.randrange(1, len(w) - 1); kind = rng.random()
    words[i] = w[:k] + w[k + 1] + w[k] + w[k + 2:] if kind < .3 else w[:k] + w[k + 1:] if kind < .6 else w[:k] + w[k] + w[k:] if kind < .75 else w[:k] + rng.choice("abcdefghijklmnopqrstuvwxyz") + w[k + 1:]
    if kind > .9 and i == len(words) - 1: words[i] = w[:max(4, len(w) - 2)]
    return " ".join(words)

def score(model, held, crowd=()):
    """How often the text of a held-out question is the nearest, among the nearest three, and among the nearest twenty."""
    texts = [t for _, p, _ in held for t, _ in p]; qs = [(q, i, k) for i, (_, l) in enumerate(x for _, p, _ in held for x in p) for k, q in enumerate(l[:3])]
    all_ = texts + [t for _, _, tr in held for t in tr] + list(crowd)
    sims = model.all([q for q, _, _ in qs]) @ model.all(all_).T; kind = np.array([k for _, _, k in qs])
    rank = np.array([(sims[n] > sims[n, i]).sum() for n, (_, i, _) in enumerate(qs)])
    return {"first": round(float((rank < 1).mean()), 3), "three": round(float((rank < 3).mean()), 3), "twenty": round(float((rank < 20).mean()), 3), "by kind": [round(float((rank[kind == k] < 3).mean()), 3) for k in range(3)], "of": len(qs)}

def grouped(data, base, size, rng):
    """The topics in a new order each time, in groups that are alike: the wrong answers of a batch are then hard ones."""
    v = np.stack([np.mean([base[q] for _, l in p for q in l], 0) for _, p, _ in data]); v /= np.linalg.norm(v, axis=1, keepdims=True); like = v @ v.T
    left, groups = set(range(len(data))), []
    for i in rng.sample(range(len(data)), len(data)):
        if i not in left: continue
        near = [j for j in np.argsort(-like[i]).tolist() if j in left and j != i][:size * 2]; group = [i] + rng.sample(near, min(size - 1, len(near))); left -= set(group); groups.append(group)
    rng.shuffle(groups)
    return [data[i] for g in groups for i in g]

def train(model, data, epochs=8, topics=16, lr=4e-5, scale=20., seed=2, slips=.12, near=.8, alike=4, half=True):
    rng = random.Random(seed); torch.manual_seed(seed)
    # Two topics can hold the same question: a text whose own question nearly equals this one is not wrong, so it does not count as a negative.
    every = [q for _, p, _ in data for _, l in p for q in l]; base = dict(zip(every, model.all(every)))
    topics = min(topics, len(data)); steps = epochs * (len(data) // topics); no = ("bias", "LayerNorm.weight"); model.m.embeddings.word_embeddings.weight.requires_grad_(False)  # with few texts the words themselves stay as they were
    opt = torch.optim.AdamW([{"params": [p for n, p in model.m.named_parameters() if p.requires_grad and not n.endswith(no)], "weight_decay": .01}, {"params": [p for n, p in model.m.named_parameters() if n.endswith(no)], "weight_decay": 0.}], lr=lr)
    plan = torch.optim.lr_scheduler.LambdaLR(opt, lambda s: min(1, (s + 1) / (steps * .1)) * max(0., (steps - s) / steps))
    began, step, total = time.time(), 0, 0.
    for e in range(epochs):
        order = data[:]; rng.shuffle(order); model.train(); order = grouped(order, base, alike, rng) if alike else order
        for at in range(0, len(order) - topics + 1, topics):
            part = order[at:at + topics]; texts = [t for _, p, _ in part for t, _ in p][:topics * 8]; full = topics * 8
            asked = [(q, i) for i, l in enumerate([l for _, p, _ in part for _, l in p][:full]) for q in l]
            asked = rng.sample(asked, topics * 16) if len(asked) >= topics * 16 else asked + rng.choices(asked, k=topics * 16 - len(asked))
            every_ = (texts + [t for _, _, tr in part for t in tr])[:full]; every_ += [rng.choice(rng.choice(data)[1])[0] for _ in range(full - len(every_))]
            qs = [q for q, _ in asked]; own = torch.tensor([i for _, i in asked], device=DEV)
            v = np.stack([base[q] for q in qs]); same = torch.from_numpy(v @ v.T).to(DEV)
            like = torch.full((len(qs), full), -1., device=DEV).scatter_reduce(1, own.expand(len(qs), -1), same, "amax")  # this question to the questions of each text
            right = F.one_hot(own, full).bool(); has = right.any(0).float()
            with torch.autocast(DEV, torch.bfloat16, enabled=half): a = model.shaped([slip(q, rng) if rng.random() < slips else q for q in qs], (6, 8), (2, 16)); b = model.shaped(every_, (4, 16), (2, 24), (2, 32))
            s = (a.float() @ b.float().T * scale).masked_fill((like > near) & ~right, -1e4)
            loss = F.cross_entropy(s, own) + .5 * ((torch.logsumexp(s, 0) - torch.logsumexp(s.masked_fill(~right, -1e4), 0)) * has).sum() / has.sum()  # each question picks its text, and each text its questions
            loss.backward(); total += loss.item(); step += 1
            torch.nn.utils.clip_grad_norm_(model.parameters(), 1.); opt.step(); plan.step(); opt.zero_grad(set_to_none=True)
            if step in (10, 40): print(f"  step {step} of {steps}, {time.time() - began:.0f} s", flush=True)
        print(f"epoch {e + 1}: loss {total / (len(order) // topics):.3f}, {time.time() - began:.0f} s", flush=True); total = 0.
    del opt, plan
    if DEV == "mps": torch.mps.empty_cache()

def mix(model, first, last, share):
    """Between the model as it was and as it is after the training: so it keeps more of what it knew about texts that are unlike the pairs."""
    with torch.no_grad():
        for n, p in model.named_parameters(): p.copy_((first[n] + share * (last[n] - first[n])).to(p.device))

def load(folder): return Encoder(folder).to(DEV)

def parts(data):
    """Every ninth topic is never trained on: the measure for this model."""
    out = [int(hashlib.md5(b[1][0][0].encode()).hexdigest(), 16) % 9 == 0 for b in data]
    return [b for b, o in zip(data, out) if o], [b for b, o in zip(data, out) if not o]

if __name__ == "__main__":
    a = argparse.ArgumentParser(); a.add_argument("out"); a.add_argument("--pairs", default=os.path.join(os.path.dirname(os.path.abspath(__file__)), "pairs.txt"))
    a.add_argument("--crowd", help="a file with one text per line: the held-out texts are looked for among these"); a.add_argument("--all", action="store_true", help="train on the held-out topics too: for the last model")
    a.add_argument("--epochs", type=int, default=8); a.add_argument("--lr", type=float, default=4e-5); a.add_argument("--topics", type=int, default=16); a.add_argument("--seed", type=int, default=2)
    a.add_argument("--alike", type=int, default=4, help="so many topics that are alike go into a batch together"); a.add_argument("--near", type=float, default=.8, help="a text whose own question is this near to the asked one is no wrong answer")
    a.add_argument("--shares", type=float, nargs="+", default=[1.], help="less than 1 stays nearer to the model as it was"); a = a.parse_args()
    data = blocks([a.pairs]); held, keep = parts(data); keep = data if a.all else keep
    crowd = [l for l in open(a.crowd, encoding="utf-8").read().splitlines() if len(l.split()) > 1][:4500] if a.crowd else []
    print(f"{len(data)} topics, {sum(len(p) for _, p, _ in data)} texts, {sum(len(q) for _, p, _ in data for _, q in p)} questions; {len(held)} topics held out; {vars(a)}", flush=True)
    model = Encoder().to(DEV); first = {n: p.detach().cpu().clone() for n, p in model.named_parameters()}
    print("before", json.dumps(score(model, held, crowd)), flush=True)
    train(model, keep, epochs=a.epochs, topics=a.topics, lr=a.lr, seed=a.seed, alike=a.alike, near=a.near)
    last = {n: p.detach().cpu().clone() for n, p in model.named_parameters()}
    for share in a.shares:
        mix(model, first, last, share); model.m.save_pretrained(f"{a.out}/{share}"); model.tok.save_pretrained(f"{a.out}/{share}")
        print("share", share, "trained on these too" if a.all else json.dumps(score(model, held, crowd)), flush=True)
