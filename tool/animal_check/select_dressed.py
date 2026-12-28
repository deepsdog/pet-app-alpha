"""Adds training photos of dressed-up pets, people holding pets, and people in
clothes without a pet (train_boxes.csv) to sel.csv, full.txt and crop.txt. The
first model saw too few of them and refused a poodle in a shirt and glasses."""
import pandas as pd

B = pd.read_csv("train_boxes.csv", names="id kind label x0 x1 y0 y1".split())
B["area"] = (B.x1 - B.x0) * (B.y1 - B.y0)
pets = B[B.kind == "P"].sort_values("area").groupby("id").last()
people = B[B.kind == "H"]
clothes = B[B.kind == "C"].join(pets[["x0", "x1", "y0", "y1", "area"]].add_prefix("pet_"), on="id", how="inner")

# Dressed: the middle of the clothing lies inside the pet, and nobody else is there.
x, y = (clothes.x0 + clothes.x1) / 2, (clothes.y0 + clothes.y1) / 2
on_pet = clothes[x.between(clothes.pet_x0, clothes.pet_x1) & y.between(clothes.pet_y0, clothes.pet_y1)
                 & (clothes.pet_area > 0.08) & (clothes.area < 1.1 * clothes.pet_area)]
dressed = pets.loc[sorted(set(on_pet.id) - set(people.id))]
together = pets[(pets.area > 0.05) & pets.index.isin(people.id)]
alone = people[(people.area > 0.1) & ~people.id.isin(pets.index) & people.id.isin(B[B.kind == "C"].id)]
alone = alone.drop_duplicates("id").set_index("id")


def rows(d, kind, y, most):
    d = d.sample(min(most, len(d)), random_state=1)
    return pd.DataFrame({"split": "train", "id": d.index, "y": y, "cls": kind,
                         "area": d.area.round(4) if y else 0, "person": kind != "dressed"})


N = pd.concat([rows(dressed, "dressed", 1, 3000), rows(together, "with_person", 1, 2500), rows(alone, "person", 0, 3500)])
N["fold"] = ["ev" if int(i[:4], 16) % 5 < 2 else "tr" for i in N.id]
S = pd.concat([pd.read_csv("sel.csv"), N]).drop_duplicates("id")
S.to_csv("sel.csv", index=False)
crop = open("crop.txt").read().split() + list(N[(N.fold == "ev") | (N.y == 0)].id)
open("full.txt", "w").write("\n".join(S.id))
open("crop.txt", "w").write("\n".join(dict.fromkeys(crop)))
print(N.groupby(["cls", "fold"]).size())
