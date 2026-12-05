#!/bin/sh
# Downloads the model files TinyFind's described search reads. TinyFind itself never goes online.
set -e
dest="$HOME/Library/Application Support/TinyFind/models/blink-8M"
base="https://huggingface.co/minishlab/blink-8M/resolve/54c84674b9493639220a4762db2ce261a61daa4d"
mkdir -p "$dest"
while read -r sha file; do
    curl -fsSL "$base/$file" -o "$dest/$file.part"
    echo "$sha  $dest/$file.part" | shasum -a 256 -c --status || { echo "$file does not match its checksum"; exit 1; }
    mv "$dest/$file.part" "$dest/$file"
done <<FILES
37cd76732f3877bd1863b9dbc209984ebd70f8361e4e322f8d06426848e0ced1 tokenizer.json
e10d60e7e4b2cbaafaf3282f1eec108b597047f8013088f77178aa2ef0055866 model.safetensors
FILES
echo "Saved blink-8M to $dest"
