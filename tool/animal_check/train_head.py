"""Trains the last layer (animal / no animal) on the network's features and
prints how it does on the test photos (40%, never used for training)."""
import json
import sys

import numpy as np
import pandas as pd
from sklearn.linear_model import LogisticRegression


def features(name, views):
    ids = open(f"{name}.txt").read().split()
    x = np.zeros((len(ids), views, 960), "f4")
    for k in range(4):
        x[k::4] = np.fromfile(f"js_{name}_{k}.bin", "f4").reshape(-1, views, 960)
    return ids, x


# Pets that Open Images has few photos of count more.
SMALL_PETS = ("Rabbit Hamster Mouse Tortoise Turtle Hedgehog Porcupine Parrot Canary Snake Lizard Frog Goldfish "
              "Squirrel Chicken Duck Goose Goat").split() + ["Sea turtle"]

D = pd.read_csv("sel.csv")
ids, F = features("full", 1)
assert ids == list(D.id)
F, train = F[:, 0], (D.fold == "tr").values
mean, sd = F[train].mean(0), F[train].std(0) + 1e-3

# Parts of photos without animals are extra examples of "no animal".
part_ids, P = features("crop", 3)
info = D.set_index("id").loc[part_ids]
parts = P[((info.fold == "tr") & (info.y == 0)).values].reshape(-1, 960)
X = np.concatenate([F[train], parts])
own = (np.where((D.y == 1) & D.person, 3.0, 1.0) * np.where((D.y == 1) & D.cls.isin(SMALL_PETS), 3.0, 1.0)
       * np.where(D.cls == "dressed", 4.0, 1.0))
y = np.r_[D.y[train], np.zeros(len(parts))]
weight = np.r_[own[train], np.full(len(parts), 0.5)]
m = LogisticRegression(C=0.01, max_iter=500).fit((X - mean) / sd, y, sample_weight=weight)

w = m.coef_[0] / sd
bias = float(m.intercept_[0] - (mean * w).sum())
json.dump({"bias": round(bias, 5), "weights": [round(float(v), 5) for v in w]}, open("head.json", "w"))


def score(x):
    return 1 / (1 + np.exp(-(x @ w + bias)))


# The function's rule: the whole photo, or the best of three parts of it.
best = pd.Series(score(F), index=ids)
closer = pd.Series(score(P.reshape(-1, 960)).reshape(-1, 3).max(1), index=part_ids)
best[part_ids] = np.maximum(best[part_ids], closer)
D["p"] = best.values
D[["id", "fold", "y", "cls", "person", "area", "p"]].to_csv("scores.csv", index=False)
E = D[~train]
T = float(sys.argv[1]) if len(sys.argv) > 1 else 0.6
animal, none = E[E.y == 1], E[E.y == 0]
print(f"accepted: animals {(animal.p >= T).mean():.1%} of {len(animal)},",
      f"with a person {(animal[animal.person].p >= T).mean():.1%} of {animal.person.sum()}")
for c in ("dressed", "Dog", "Cat", "Hedgehog", "Tortoise", "Rabbit", "Hamster", "Parrot", "Snake", "Goldfish"):
    g = animal[animal.cls == c]
    print(f"  {c} {(g.p >= T).mean():.1%} of {len(g)}")
print(f"refused: no animal {(none.p < T).mean():.1%} of {len(none)},",
      {c: f"{(g.p < T).mean():.1%} of {len(g)}" for c, g in none.groupby("cls")})
