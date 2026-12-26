"""Picks photos with and without animals from Open Images (validation + test)."""
import json
import random

import pandas as pd

random.seed(7)
names = dict(pd.read_csv("csv/class-descriptions.csv", header=None).values)
boxable = dict(pd.read_csv("csv/class-descriptions-boxable.csv", header=None).values)
names |= boxable
code = {v: k for k, v in boxable.items()}
tree = json.load(open("csv/bbox_labels_600_hierarchy.json"))


def find(node, label):
    if node["LabelName"] == label:
        return node
    return next((r for c in node.get("Subcategory", []) if (r := find(c, label))), None)


def subtree(node):
    return {node["LabelName"]}.union(*(subtree(c) for c in node.get("Subcategory", [])))


ANIMALS, PEOPLE = subtree(find(tree, code["Animal"])), subtree(find(tree, code["Person"]))
FOOD = {code[x] for x in ("Food", "Dessert", "Fruit")}
TOYS = {"Teddy bear", "Toy", "Doll", "Stuffed toy", "Sculpture", "Bronze sculpture", "Statue", "Cartoon", "Drawing"}
ANIMAL_WORDS = ("animal bird dog cat fish insect fauna wildlife puppy kitten reptile mammal horse cattle breed "
                "vertebrate beak snout fur whisker pet").split()

rows = []
for split in ("validation", "test"):
    labels = pd.read_csv(f"csv/{split}-annotations-human-imagelabels.csv")
    boxes = pd.read_csv(f"csv/{split}-annotations-bbox.csv")
    boxes = boxes[(boxes.IsDepiction == 0) & boxes.LabelName.isin(ANIMALS)]
    boxes = boxes.assign(area=(boxes.XMax - boxes.XMin) * (boxes.YMax - boxes.YMin)).sort_values("area")
    largest = boxes.groupby("ImageID").last()
    for image, found in labels[labels.Confidence == 1].groupby("ImageID").LabelName.apply(set).items():
        words = {names.get(x, "") for x in found}
        person = bool(found & PEOPLE)
        if image in largest.index:
            b = largest.loc[image]
            rows.append((split, image, 1, boxable[b.LabelName], round(b.area, 4), person))
        elif not found & ANIMALS and not any(w in " ".join(words).lower() for w in ANIMAL_WORDS):
            kind = "toy" if words & TOYS else "person" if person else "food" if found & FOOD else "scene"
            rows.append((split, image, 0, kind, 0, person))
D = pd.DataFrame(rows, columns="split id y cls area person".split())

# Pets and other animals people keep or meet; "Mammal" is left out because
# Open Images also uses it for people.
CAP = {"Dog": 1800, "Cat": 1300, "Bird": 600, "Horse": 250, "Monkey": 80, "Cattle": 80, "Butterfly": 60,
       "Insect": 60, "Falcon": 80, "Sheep": 80, "Pig": 100, "Sea turtle": 200, "Blue jay": 200, "Red panda": 200}
CAP |= {k: 200 for k in """Rabbit Hamster Mouse Tortoise Turtle Hedgehog Porcupine Parrot Canary Snake Lizard Frog
Goldfish Squirrel Otter Raccoon Chicken Duck Goose Goat Owl Alpaca Fox Sparrow Raven Spider Snail Mule Turkey Swan
Ostrich Eagle Magpie Skunk""".split()}
NONE = {"person": 4200, "scene": 2800, "food": 600, "toy": 1700}


def sample(d, cap):
    return [g.sample(min(len(g), cap[c]), random_state=1) for c, g in d.groupby("cls") if c in cap]


pos = D[D.y == 1]
S = pd.concat(sample(pos, CAP) + sample(D[D.y == 0], NONE) + [pos[pos.cls == "Teddy bear"].assign(y=0, cls="toy")])
# Every remaining photo of a person together with a (larger) animal.
S = pd.concat([S, pos[pos.person & pos.cls.isin([c for c in CAP if CAP[c] >= 80])]]).drop_duplicates("id")
S["fold"] = ["ev" if int(i[:4], 16) % 5 < 2 else "tr" for i in S.id]
S.to_csv("sel.csv", index=False)

keep = [r.id for r in S.itertuples()
        if (r.y == 0 and (r.fold == "ev" or random.random() < 0.5))
        or (r.y == 1 and r.fold == "ev" and (r.person or r.area < 0.2))]
open("full.txt", "w").write("\n".join(S.id))
open("crop.txt", "w").write("\n".join(keep))
print(S.groupby(["fold", "y"]).size())
