# Animal check model

Rebuilds `supabase/functions/check-post-photo/model.js` (docs/ANIMAL_CHECK.md). Needs about 4 GB of disk and 25 minutes; nothing here runs in the app or in CI.

```bash
mkdir -p /tmp/ml/csv && cd /tmp/ml
B=https://storage.googleapis.com/openimages
for f in 2018_04/{validation/validation,test/test}-annotations-human-imagelabels.csv \
         2018_04/class-descriptions.csv 2018_04/bbox_labels_600_hierarchy.json \
         v5/class-descriptions-boxable.csv v5/{validation,test}-annotations-bbox.csv; do
  curl -sfo csv/$(basename $f) $B/$f; done
T=<repo>/tool/animal_check
pip install tensorflow-cpu pandas pillow scikit-learn && npm i esbuild@0.25 @tensorflow/tfjs-core@4.22.0 @tensorflow/tfjs-backend-wasm@4.22.0 @jsquash/jpeg@1.6.0
python $T/select_photos.py     # sel.csv: Open Images photos with and without animals, 60% training / 40% test
$T/select_dressed.sh           # train_boxes.csv: pets, people and clothing in the training photos
python $T/select_dressed.py    # adds dressed-up pets, pets with people, and people alone to sel.csv
python $T/download_photos.py   # img/
python $T/export_network.py    # ops.json, weights.bin (MobileNetV3-Large, uint8)
cp $T/features.mjs . && for m in full crop; do for k in 0 1 2 3; do node features.mjs $k 4 $m & done; wait; done
python $T/train_head.py        # head.json, scores.csv + accuracy on the 40% test photos
python $T/write_model.py <repo> 0  # last argument: TEST_SCORE, the score of the built-in test picture
cp $T/vendor.mjs .
npx esbuild vendor.mjs --bundle --format=esm --platform=browser --external:fs --external:util --external:path --external:worker_threads --minify \
  --legal-comments=eof '--banner:js=import { createRequire } from "node:module"; const require = createRequire("file:///"); const __dirname = "/tmp";' \
  --outfile=<repo>/supabase/functions/check-post-photo/vendor.js
```

After a change run the function locally (`supabase start`, then `curl <url>/functions/v1/check-post-photo`):
it answers `{"ok": true}` when the test picture scores TEST_SCORE.
