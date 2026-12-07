#!/usr/bin/env bash
# Downloads the Rock Corpus expanded harmonic analyses (de Clercq & Temperley; CC BY 4.0) and builds rock_corpus_stats.json.
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p data && cd data
[ -f exp.zip ] || curl -sL https://rockcorpus.midside.com/harmonic_analyses/rs200_harmony_exp.zip -o exp.zip
unzip -q -o exp.zip -d exp
cd ..
python3 rock_corpus_stats.py data/exp/rs200_harmony_exp rock_corpus_stats.json > rock_corpus_stats.txt
echo "wrote corpus/rock_corpus_stats.json"
