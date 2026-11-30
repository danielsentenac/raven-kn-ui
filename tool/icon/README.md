# Application icon

A kilonova drawn for this application: the remnant, the red ejecta of the orbital plane, the blue polar
ejecta, the jet and gravitational-wave ripples.

- `kilonova.svg`: the whole icon on a rounded tile (Android icons before version 8).
- `background.svg`, `foreground.svg`: the two layers of the Android adaptive icon.

After a change, render them again into `android/app/src/main/res/mipmap-*/` (Inkscape):

```bash
for spec in mdpi:48:108 hdpi:72:162 xhdpi:96:216 xxhdpi:144:324 xxxhdpi:192:432; do
  IFS=: read d l a <<< "$spec"; R=../../android/app/src/main/res/mipmap-$d
  inkscape kilonova.svg   --export-type=png --export-filename=$R/ic_launcher.png -w $l
  inkscape background.svg --export-type=png --export-filename=$R/ic_launcher_background.png -w $a
  inkscape foreground.svg --export-type=png --export-filename=$R/ic_launcher_foreground.png -w $a
done
```

The Linux desktop launcher uses the same icon: copy `kilonova.svg` to
`~/.local/share/icons/hicolor/scalable/apps/org.ravenkn.raven_kn_logbook.svg`.
`raven_on_logbook.svg` is the icon the launcher had before (a raven on a logbook), kept here.
