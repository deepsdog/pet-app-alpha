#!/bin/bash
# Boxes of dogs and cats (P), people (H) and clothing or glasses (C) in the
# Open Images training photos: train_boxes.csv. Reads a 2.2 GB file as a stream.
set -euo pipefail
curl -sf https://storage.googleapis.com/openimages/v6/oidv6-train-annotations-bbox.csv | awk -F, -v OFS=, '
  FNR == NR {
    if ($2 ~ /^(Dog|Cat)$/) kind[$1] = "P"
    else if ($2 ~ /^(Person|Woman|Man|Boy|Girl)$/) kind[$1] = "H"
    else if ($2 ~ /^(Shirt|Glasses|Tie|Helmet|Clothing|Scarf|Jacket|Sunglasses|Dress|Fashion accessory|Hat|Sombrero|Sun hat|Goggles|Cowboy hat)$/) kind[$1] = "C"
    next
  }
  # ImageID,Source,LabelName,Confidence,XMin,XMax,YMin,YMax,IsOccluded,IsTruncated,IsGroupOf,IsDepiction
  $3 in kind && $12 == 0 { print $1, kind[$3], $3, $5, $6, $7, $8 }
' csv/class-descriptions-boxable.csv - > train_boxes.csv
