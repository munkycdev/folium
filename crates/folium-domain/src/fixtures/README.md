Synthetic pictures of computed hills. Pillow, piexif, pillow-heif and FFmpeg wrote
the files, so the parser is tested against encoders that Folium did not write.
`camera.raf` is a hand-made header around `camera.jpg`. It is not a real RAW.
`live.jpg` carries an iPhone's private block as ExifTool documents it, and `live.mov`
the matching identifier. No iPhone made them.

`guests/` holds what Folium and the site have to read in the same way (ADR 030). Python wrote it,
and the tests of both sides use it: a drawn picture as a camera would write it, with a made-up
model, name, time and place, the same as a guest gets it, and four entries of the journal.
