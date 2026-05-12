# Console Helper

This repository contains tools, scripts, and commands used frequently or infrequently.

## Scripts

### `import_sdcard.sh`
A bash script for importing files from SD cards (e.g., SDCARD1, SDCARD2) to a destination folder grouped by file creation date. Supports importing common raw and video formats in the background while displaying a progress spinner.

## Photography Workflows

### Forgiving Move Command (Zsh/Bash)
When moving files using brace expansion (e.g. `mv *.{RAF,FP2} raw/`), Zsh will default to throwing an error ("no matches found") if any of the specified extensions are not found in the directory, causing the entire command to fail. 

To handle this gracefully, add this function to your `.zshrc` (or `.bashrc`). It safely enables `nullglob` to ignore missing files without breaking the rest of your terminal session.

```bash
# Move RAW files and related formats forgivingly
move_raws() {
  # Temporarily enable nullglob to prevent "no matches found" errors
  if [ -n "$ZSH_VERSION" ]; then
    setopt localoptions nullglob
  elif [ -n "$BASH_VERSION" ]; then
    shopt -s nullglob
  fi

  local dest="raw"
  mkdir -p "$dest"
  
  for file in *.{RAF,FP2,FP3,XMP,MP4,raf,fp2,fp3,xmp,mp4}; do
    if [ -f "$file" ]; then
      mv "$file" "$dest/"
    fi
  done
  
  echo "Moved RAW files to ./$dest/"
}
```

**Usage:** Just type `move_raws` in your terminal when you are in the folder with your files. It will automatically create the `raw/` folder and move only the extensions that exist.
