# Console Helper

This repository contains tools, scripts, and commands used frequently or infrequently.

## Scripts

### `import_sdcard.sh`
A macOS Bash script that imports common photo, raw-image, and video formats from a configured SD card into date-based destination folders.

Before running it, set `SDCARDS` and `DEST` in `import_sdcard.sh` for your card-volume names and import directory. Then run:

```bash
bash import_sdcard.sh
```

The script scans supported media once, then groups imports by each file's creation date (falling back to modification date). In a terminal it shows a scan spinner followed by determinate copy progress; redirected output uses plain scan and final-progress lines suitable for logs.

Files that already exist at the same date-and-filename destination are skipped. The completion summary lists copied, skipped, and failed files, plus newly created or updated date folders when applicable. Copy failures include per-file details and make the script exit with status `1`; otherwise it exits successfully.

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
