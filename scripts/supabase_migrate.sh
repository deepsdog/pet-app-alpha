#!/usr/bin/env bash
# Menerapkan migration supabase/migrations/*.sql yang belum ada di database.
# Dipakai oleh .github/workflows/supabase-deploy.yml; bisa juga dijalankan manual
# dengan variabel PGHOST/PGPORT/PGUSER/PGPASSWORD/PGDATABASE yang sudah diisi.
#
#   bash scripts/supabase_migrate.sh cek        # hanya tampilkan rencana
#   bash scripts/supabase_migrate.sh jalankan   # terapkan yang belum
#   bash scripts/supabase_migrate.sh otomatis   # = jalankan, tetapi hanya bila
#                                               #   pencatatan sudah pernah dibuat
#
# Pencatatan memakai tabel standar Supabase supabase_migrations.schema_migrations
# (sama dengan Supabase CLI), satu baris per versi (001, 002, ...).
#
# Migration 001-018 dulu dijalankan manual lewat SQL Editor, jadi belum tercatat.
# Untuk versi itu skrip mengecek "penanda": satu objek yang hanya dibuat oleh
# migration tersebut. Bila penandanya sudah ada di database, migration dianggap
# sudah jalan dan hanya dicatat (tidak dijalankan ulang). Setiap migration
# dijalankan dalam satu transaksi, jadi bila gagal tidak ada yang berubah.
#
# Migration baru (019 dst.) cukup ditambahkan ke supabase/migrations/ dan jangan
# dijalankan manual lagi di SQL Editor: workflow yang menjalankan dan mencatatnya.
set -euo pipefail

MODE=${1:-cek}
case "$MODE" in cek|jalankan|otomatis) ;; *) echo "mode tidak dikenal: $MODE" >&2; exit 2 ;; esac
DIR=${MIGRATIONS_DIR:-supabase/migrations}
SUMMARY=${GITHUB_STEP_SUMMARY:-/dev/null}
OUTPUT=${GITHUB_OUTPUT:-/dev/null}
export PGDATABASE=${PGDATABASE:-postgres}
export PGCONNECT_TIMEOUT=${PGCONNECT_TIMEOUT:-20}
export PGAPPNAME=kumpaw-migrate

q() { psql -X -q -At -v ON_ERROR_STOP=1 -c "$1"; }

fn()  { echo "exists(select 1 from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = '$1' and p.proname = '$2')"; }
rel() { echo "(to_regclass('$1') is not null)"; }
col() { echo "exists(select 1 from information_schema.columns where table_schema = '$1' and table_name = '$2' and column_name = '$3')"; }

declare -A MARK=(
  [001]="$(rel public.profiles)"
  [002]="$(fn public publish_discovery)"
  [003]="$(fn public delete_my_account)"
  [004]="exists(select 1 from pg_policies where schemaname = 'storage' and tablename = 'objects' and policyname = 'pet_media_read')"
  [005]="$(col public pets weight_kg)"
  [006]="$(fn private admin_feature_merchant)"
  [007]="$(fn public report_community_message)"
  [008]="exists(select 1 from pg_trigger where tgname = 'profiles_handover_communities')"
  [009]="$(fn private purge_merchant_applications)"
  [010]="$(rel public.merchant_applications_document)"
  [011]="$(fn public friends_on_map)"
  [012]="$(col public merchants is_demo)"
  [013]="$(fn private strangers_around)"
  [014]="$(fn public add_post_comment)"
  [015]="$(fn public admin_orphan_post_media)"
  [016]="$(rel private.lost_pets_review)"
  [017]="$(fn public mengandung_kata_kasar)"
  [018]="$(fn public flash_status)"
)

echo "Database: ${PGUSER:-?}@${PGHOST:-?}:${PGPORT:-5432}/$PGDATABASE"
q "select 1" >/dev/null

declare -A TRACKED=()
if [ "$(q "select to_regclass('supabase_migrations.schema_migrations') is not null")" = t ]; then
  while IFS= read -r v; do [ -n "$v" ] && TRACKED[$v]=1; done < <(q "select version from supabase_migrations.schema_migrations")
fi
BOOTSTRAPPED=false; [ ${#TRACKED[@]} -gt 0 ] && BOOTSTRAPPED=true

shopt -s nullglob
FILES=("$DIR"/*.sql)
[ ${#FILES[@]} -gt 0 ] || { echo "Tidak ada file di $DIR" >&2; exit 1; }

RECORD=()   # sudah ada di database, tinggal dicatat
PENDING=()  # perlu dijalankan
LAST_APPLIED=""
{
  echo "### Migration Supabase (mode: $MODE)"
  echo
  echo "| Versi | File | Status |"
  echo "|---|---|---|"
} >>"$SUMMARY"
printf '%-6s %-40s %s\n' VERSI FILE STATUS
for f in "${FILES[@]}"; do
  name=$(basename "$f")
  [[ $name =~ ^([0-9]+)_(.+)\.sql$ ]] || { echo "Nama file tidak sesuai pola NNN_nama.sql: $name" >&2; exit 1; }
  v=${BASH_REMATCH[1]}
  if [ -n "${TRACKED[$v]:-}" ]; then
    st="sudah (tercatat)"; LAST_APPLIED=$v
  elif [ -n "${MARK[$v]:-}" ] && [ "$(q "select ${MARK[$v]}")" = t ]; then
    st="sudah (terdeteksi, akan dicatat)"; RECORD+=("$f"); LAST_APPLIED=$v
  else
    st="BELUM, akan dijalankan"; PENDING+=("$f")
  fi
  printf '%-6s %-40s %s\n' "$v" "$name" "$st"
  echo "| $v | $name | $st |" >>"$SUMMARY"
done

# Peringatan bila ada yang belum jalan padahal versi sesudahnya sudah ada
# (contoh wajar: 016 setelah 017, sudah dirancang aman).
for f in "${PENDING[@]}"; do
  v=$(basename "$f"); v=${v%%_*}
  if [[ -n $LAST_APPLIED && $v < $LAST_APPLIED ]]; then
    echo "::warning::$(basename "$f") belum jalan padahal versi $LAST_APPLIED sudah ada; akan dijalankan sekarang (urutan tidak berurutan)."
  fi
done

echo
echo "Ringkasan: ${#RECORD[@]} akan dicatat, ${#PENDING[@]} akan dijalankan."
{ echo; echo "Ringkasan: ${#RECORD[@]} akan dicatat, ${#PENDING[@]} akan dijalankan."; } >>"$SUMMARY"

if [ "$MODE" = cek ]; then
  echo "Mode cek: database tidak diubah."
  echo "diterapkan=false" >>"$OUTPUT"
  exit 0
fi
if [ "$MODE" = otomatis ] && [ "$BOOTSTRAPPED" = false ]; then
  msg="Pencatatan migration belum pernah dibuat. Jalankan workflow ini sekali secara manual (Run workflow, mode jalankan). Database tidak diubah."
  echo "::warning::$msg"; { echo; echo "**$msg**"; } >>"$SUMMARY"
  echo "diterapkan=false" >>"$OUTPUT"
  exit 0
fi

q "create schema if not exists supabase_migrations;
   create table if not exists supabase_migrations.schema_migrations (version text not null primary key, statements text[], name text);"

record_sql() { # versi, nama
  echo "insert into supabase_migrations.schema_migrations (version, name, statements) values ('$1', '$2', '{}') on conflict (version) do nothing;"
}

for f in "${RECORD[@]}"; do
  name=$(basename "$f" .sql); v=${name%%_*}
  q "$(record_sql "$v" "${name#*_}")"
  echo "Dicatat: $name"
done

for f in "${PENDING[@]}"; do
  name=$(basename "$f" .sql); v=${name%%_*}
  echo "::group::Menjalankan $name"
  # -1: satu transaksi untuk file tanpa begin/commit; file yang sudah punya
  # begin/commit sendiri tetap atomik. Pencatatan ikut di akhir.
  if ! { cat "$f"; echo; record_sql "$v" "${name#*_}"; } | psql -X -q -1 -v ON_ERROR_STOP=1 -f - ; then
    echo "::endgroup::"
    echo "::error::Migration $name GAGAL dan dibatalkan (tidak ada perubahan dari file ini). Migration sesudahnya tidak dijalankan."
    { echo; echo "**GAGAL: $name** (dibatalkan, migration sesudahnya tidak dijalankan)"; } >>"$SUMMARY"
    echo "diterapkan=false" >>"$OUTPUT"
    exit 1
  fi
  # File dengan begin/commit sendiri sudah commit sebelum baris pencatatan;
  # pastikan tercatat juga.
  q "$(record_sql "$v" "${name#*_}")"
  echo "::endgroup::"
  echo "Berhasil: $name"
  echo "| $v | $(basename "$f") | berhasil dijalankan |" >>"$SUMMARY"
done

echo "diterapkan=true" >>"$OUTPUT"
echo "Selesai."
