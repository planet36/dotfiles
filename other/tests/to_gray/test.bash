# shellcheck shell=bash
# SPDX-FileCopyrightText: Steven Ward
# SPDX-License-Identifier: MPL-2.0
# Test the to_gray found on PATH on inputs built from ImageMagick's wizard: image.
#
# Usage: bash test.bash
#
# The inputs are built in a temporary directory, which is removed afterward.  The test needs
# to_gray, magick, djpeg, and cjpeg, and python3 with Pillow.  A check whose input magick or
# Pillow cannot make is reported as SKIP.  Every check prints PASS, FAIL, or SKIP, and the
# exit status is 1 if any check failed.
#
# A canary checks that Pillow still lacks something that to_gray works around.  Once a
# Pillow release adds it, the canary prints STALE and names the workaround to revisit.  That
# leaves the exit status alone, since the workaround still gives a right answer.  Retest the
# workaround's case without it before removing it.
#
# The workarounds and canaries were last checked against Pillow 13.0.0 on Python 3.14, with
# libavif 1.4.2 behind the AVIF plugin.  After an upgrade, update these versions once every
# check passes and any STALE canary has been looked into.
set -o nounset -o pipefail

for TOOL in to_gray magick djpeg cjpeg python3
do
    if ! command -v "$TOOL" > /dev/null
    then
        printf 'test.bash needs %s.\n' "$TOOL" >&2
        exit 2
    fi
done

PY=$(realpath -- "$(command -v to_gray)") || exit
WORK=$(mktemp --directory) || exit
trap 'rm -rf -- "${WORK}"' EXIT
cd -- "$WORK" || exit

FAILURES=0

# Run the command after $1 quietly, and report it as check $1.
check()
{
    local NAME="${1}"
    shift
    if "${@}" > /dev/null 2>&1
    then
        printf 'PASS  %s\n' "$NAME"
    else
        printf 'FAIL  %s\n' "$NAME"
        FAILURES=$((FAILURES + 1))
    fi
}

skip() { printf 'SKIP  %s (%s)\n' "${1}" "${2}"; }

# Run the command after $1 and $2 quietly.  It succeeds while Pillow still lacks what $1
# says, and when it fails, the workaround that $2 names may no longer be needed.
STALE=0
canary()
{
    local NAME="${1}" WORKAROUND="${2}"
    shift 2
    if "${@}" > /dev/null 2>&1
    then
        printf 'PASS  %s\n' "$NAME"
    else
        printf 'STALE %s (revisit %s)\n' "$NAME" "$WORKAROUND"
        STALE=$((STALE + 1))
    fi
}

# Run the Python statements $1 with io, sys, and Pillow's Image imported and the other
# arguments in sys.argv, and succeed unless one of them raises.
pillow()
{
    python3 -I -c "import io, sys
from PIL import Image
${1}" "${@:2}"
}

# Each helper below succeeds when its image files compare as named.
same_pixels() { [[ "$(magick compare -metric AE "${1}" "${2}" null: 2>&1)" == '0 (0)' ]]; }
same_alpha()
{
    # Some ImageMagick security policies refuse the /dev/fd path of a <(...) here.
    magick "${2}" -alpha extract "${WORK}/alpha.miff" || return 1
    [[ "$(magick "${1}" -alpha extract miff:- | magick compare -metric AE - \
        "${WORK}/alpha.miff" null: 2>&1)" == '0 (0)' ]]
}
rmse_under()  # LIMIT A B
{
    local RMSE
    RMSE=$(magick compare -metric RMSE "${2}" "${3}" null: 2>&1 | sed -E 's/.*\((.*)\)/\1/')

    # When magick cannot compare the images, RMSE holds its error message, which awk reads as 0.
    [[ "$RMSE" =~ ^[0-9.]+(e[-+]?[0-9]+)?$ ]] || return 1
    awk -v r="$RMSE" -v l="${1}" 'BEGIN { exit !(r + 0 < l + 0) }'
}
is_gray() { [[ "$(magick identify -format '%[colorspace]' "${1}[0]")" == *Gray ]]; }

# magick reads a gray AVIF as sRGB, so this checks the pixels rather than the colorspace.
has_gray_pixels() { [[ "$(magick identify -format '%[type]' "${1}[0]")" == Grayscale* ]]; }

# Each of these fails for a file that magick cannot read, so a missing output fails its check.
has_alpha() { [[ "$(magick identify -format '%A' "${1}[0]")" == Blend ]]; }
no_alpha() { [[ "$(magick identify -format '%A' "${1}[0]")" == Undefined ]]; }
has_icc() { [[ "$(magick identify -format '%[profiles]' "${1}")" == *icc* ]]; }
no_icc()
{
    local PROFILES
    PROFILES=$(magick identify -format '%[profiles]' "${1}") && [[ "$PROFILES" != *icc* ]]
}

oriented() { [[ "$(magick identify -format '%[orientation]' "${1}")" == "${2}" ]]; }
same_mtime() { [[ "$(stat -c %Y -- "${1}")" == "$(stat -c %Y -- "${2}")" ]]; }
frame_count() { magick identify -ping "${1}" 2>/dev/null | wc -l; }
delays() { magick identify -ping -format '%T,' "${1}"; }
same_delays() { [[ "$(delays "${1}")" == "$(delays "${2}")" ]]; }
loop_count()
{
    python3 -I -c 'import sys; from PIL import Image
print(Image.open(sys.argv[1]).info.get("loop"))' "${1}"
}
pillow_mode()
{
    python3 -I -c 'import sys; from PIL import Image; print(Image.open(sys.argv[1]).mode)' \
        "${1}"
}

# Succeed when A holds each KEY in the info that Pillow reads from it and B holds the same
# value.  The key "qtable" stands for a JPEG's first quantization table, which is the one that
# its Y channel or a CMYK channel uses.
same_info()  # A B KEY...
{
    pillow '
a, b = Image.open(sys.argv[1]), Image.open(sys.argv[2])
for key in sys.argv[3:]:
    if key == "qtable":
        assert a.quantization[0] == b.quantization[0]
    else:
        assert key in a.info and a.info[key] == b.info.get(key)' "${@}"
}

# Print the artist of each page of TIFF $1, and then the EXIF date, XMP, and IPTC of its first.
tiff_tags()
{
    magick identify -format '%[tiff:artist]\n' "${1}" &&
        magick identify -format '%[EXIF:DateTimeOriginal]\n' "${1}[0]" &&
        magick "${1}[0]" XMP:- && magick "${1}[0]" IPTC:-
}
same_tiff_tags()
{
    tiff_tags "${1}" > "${WORK}/tags-a" && tiff_tags "${2}" > "${WORK}/tags-b" &&
        cmp "${WORK}/tags-a" "${WORK}/tags-b"
}
same_loop() { [[ "$(loop_count "${1}")" == "$(loop_count "${2}")" ]]; }

# Succeed when B has as many frames as A and each one, composited, is within RMSE LIMIT of
# the same frame of A.  Each frame is compared alone, since -append would give every frame
# the colorspace of the first.
frames_under()  # LIMIT A B
{
    local N I
    N=$(frame_count "${2}")
    [[ "$N" -gt 1 && "$(frame_count "${3}")" == "$N" ]] || return 1
    for (( I = 0; I < N; I++ ))
    do
        magick "${2}" -coalesce \( -clone "$I" \) -delete 0--2 "${WORK}/frame-a.miff" &&
            magick "${3}" -coalesce \( -clone "$I" \) -delete 0--2 "${WORK}/frame-b.miff" &&
            rmse_under "${1}" "${WORK}/frame-a.miff" "${WORK}/frame-b.miff" || return 1
    done
}

# Succeed when every pixel of the APNG, MPO, or AVIF B is gray, B has as many frames as A,
# and each one is within LIMIT levels of the Rec709 luma of the same frame of A and keeps its
# alpha and duration.  magick reads only the first frame of an APNG or MPO, and it may lack
# AVIF.
pillow_frames_under()  # LIMIT A B
{
    python3 -I - "${@}" <<'EOF'
import sys
from PIL import Image, ImageChops, ImageSequence
limit, a, b = int(sys.argv[1]), Image.open(sys.argv[2]), Image.open(sys.argv[3])
assert a.n_frames == b.n_frames > 1 and a.info.get("loop") == b.info.get("loop")
for fa, fb in zip(ImageSequence.Iterator(a), ImageSequence.Iterator(b)):
    ra, rb = fa.convert("RGBA"), fb.convert("RGBA")
    red, green, blue, _ = rb.split()
    assert ImageChops.difference(red, green).getbbox() is None
    assert ImageChops.difference(green, blue).getbbox() is None
    luma = ra.convert("RGB").convert("L", (0.2126, 0.7152, 0.0722, 0))
    assert ImageChops.difference(luma, rb.convert("L")).getextrema()[1] <= limit
    assert ImageChops.difference(ra.getchannel("A"), rb.getchannel("A")).getbbox() is None
    assert fa.info.get("duration") == fb.info.get("duration")
EOF
}
fails() { ! "${@}"; }

# Print the type and contents of each text chunk of PNG $1 in order.  With -icc as $2, leave
# out a chunk that holds an ICC profile under ImageMagick's "Raw profile type" key.
text_chunks()
{
    python3 -I - "${@}" <<'EOF'
import sys
with open(sys.argv[1], "rb") as f:
    f.seek(8)
    while len(header := f.read(8)) == 8:
        kind, data = header[4:], f.read(int.from_bytes(header[:4]))
        f.read(4)
        icc = data.startswith((b"Raw profile type icc\0", b"Raw profile type icm\0"))
        if kind in (b"tEXt", b"zTXt", b"iTXt") and not (icc and sys.argv[2:] == ["-icc"]):
            print(kind, data)
EOF
}
same_text()
{
    [[ -n "$(text_chunks "${2}")" && "$(text_chunks "${1}" -icc)" == "$(text_chunks "${2}")" ]]
}

#################### Inputs

mkdir in ref a b || exit
cd in || exit

CIRCLE=(-size 64x64 xc:none -fill red -draw 'circle 32,32 32,10')
magick wizard: PNG24:color.png
magick wizard: -colorspace Gray gray.png
magick wizard: -colorspace Gray -depth 16 gray16.png
magick "${CIRCLE[@]}" PNG32:rgba.png
magick "${CIRCLE[@]}" t.gif

# Three 32-bit BMPs.  ImageMagick's header masks its alpha.  Pillow stores alpha in the fourth
# byte under a header that calls that byte reserved.  The last has every fourth byte 0.
magick "${CIRCLE[@]}" BMP:masked.bmp
python3 -I - masked.bmp unmasked.bmp zeroed.bmp <<'EOF' || exit
import sys
from PIL import Image
im = Image.open(sys.argv[1])
im.save(sys.argv[2])
Image.new("RGBA", im.size, (0, 200, 0, 0)).save(sys.argv[3])
EOF
magick wizard: -colorspace Lab lab.tif
magick wizard: -colorspace YCbCr ycbcr.tif
magick wizard: color.psd
magick wizard: icc.jpg
magick wizard: +profile '*' plain.jpg
magick wizard: -colorspace CMYK cmyk.jpg
magick wizard: ppm:- | cjpeg -rgb > rgb.jpg
magick wizard: ../wizard.icc

# Pillow cannot write an EXIF orientation into a JPEG without re-encoding it, and magick
# writes one only into EXIF that already exists, so the EXIF block is spliced in by hand.
python3 -I - plain.jpg exif.jpg <<'EOF' || exit
import struct, sys
data = open(sys.argv[1], "rb").read()
ifd = struct.pack(">H", 1) + struct.pack(">HHIHH", 0x0112, 3, 1, 6, 0) + struct.pack(">I", 0)
app1 = b"Exif\0\0" + b"MM" + struct.pack(">HI", 42, 8) + ifd
segment = b"\xff\xe1" + struct.pack(">H", len(app1) + 2) + app1
open(sys.argv[2], "wb").write(data[:2] + segment + data[2:])
EOF
magick exif.jpg -profile ../wizard.icc iccexif.jpg

# cjpeg -rgb marks a JPEG as RGB twice, with an Adobe marker and with the component IDs "R",
# "G", and "B".  Each copy below keeps only one of the two marks.
python3 -I - rgb.jpg rgb-ids.jpg rgb-adobe.jpg <<'EOF2' || exit
import struct, sys
src = open(sys.argv[1], "rb").read()

def segment(data, marker):
    at = 2
    while data[at + 1] != marker:
        at += 2 + struct.unpack(">H", data[at + 2:at + 4])[0]
    return at, at + 2 + struct.unpack(">H", data[at + 2:at + 4])[0]

start, end = segment(src, 0xEE)
open(sys.argv[2], "wb").write(src[:start] + src[end:])

data = bytearray(src)
sof, _ = segment(data, 0xC0)
sos, _ = segment(data, 0xDA)
for i in range(3):
    data[sof + 10 + 3 * i] = 1 + i
    data[sos + 5 + 2 * i] = 1 + i
open(sys.argv[3], "wb").write(data)
EOF2

# Each frame of anim.gif is cleared to transparent before the next is drawn.  restore.gif
# draws a square on a transparent canvas, then undraws each later square before the next by
# a disposal that restores the previous frame.  The second frame of apng.png is blended over
# a cleared canvas, so its pixels are half transparent where the first frame's were opaque.
magick wizard: -resize 50% half.png
DOT=(-size 64x64 xc:none -fill red -draw 'circle 20,32 20,15')
DOT2=(-size 64x64 xc:none -fill blue -draw 'circle 44,32 44,15')
magick -dispose Background -delay 10 \( "${DOT[@]}" \) -delay 30 \( "${DOT2[@]}" \) -loop 2 \
    anim.gif
magick -size 64x64 -dispose None -delay 10 \
    \( xc:none -fill yellow -draw 'rectangle 0,0 20,63' \) -dispose Previous -delay 20 \
    \( -size 20x20 xc:red -repage +30+5 \) \( -size 20x20 xc:blue -repage +30+35 \) -loop 0 \
    restore.gif
magick -delay 20 half.png -delay 40 \( half.png -negate \) -loop 0 anim.webp
magick half.png -alpha set -channel A -evaluate set 50% +channel -define webp:lossless=true \
    lossless.webp
magick -delay 20 half.png -delay 40 \( half.png -negate \) -loop 0 \
    -define webp:lossless=true lossless-anim.webp
magick half.png \( half.png -negate \) pages.tif
python3 -I -c 'from PIL import Image
Image.new("RGBA", (4, 4), (90, 90, 90, 0)).save("hidden.webp", lossless=True, exact=True)'
magick half.png -profile ../wizard.icc icc.tif
magick half.png -compress zip zip.tif

# Images that carry the metadata that to_gray keeps.  A YCbCr JPEG and a CMYK one take
# different paths through to_gray, so there is one of each.
python3 -I - half.png <<'EOF' || exit
import sys
from PIL import Image
im = Image.open(sys.argv[1]).convert("RGB")
exif = Image.Exif()
exif[0x013B] = "An artist"
kept = {"exif": exif, "xmp": b"<x:xmpmeta xmlns:x='adobe:ns:meta/'/>", "dpi": (300, 300)}
jpeg = {"comment": b"A comment", "progressive": True, "quality": 60}
im.save("meta.jpg", **kept, **jpeg)
im.convert("CMYK").save("metacmyk.jpg", **kept, **jpeg)
im.save("meta.png", **kept)
im.save("meta.webp", **kept)
EOF

# Two TIFFs of two pages, one uncompressed and one not.  Each page names its own artist, and
# the first also holds XMP, EXIF, and IPTC stored as 32-bit integers, as ExifTool stores it.
# Pillow cannot write EXIF into a compressed TIFF, so the EXIF is appended by hand, and its
# offset replaces a placeholder.
python3 -I - half.png <<'EOF' || exit
import struct, sys
from PIL import Image, TiffImagePlugin
ARTIST, XMP, IPTC, EXIF, DATE_ORIGINAL = 315, 700, 33723, 34665, 36867
ASCII, BYTE, LONG, UNDEFINED = 2, 1, 4, 7
im = Image.open(sys.argv[1]).convert("RGB")
first, second = TiffImagePlugin.ImageFileDirectory_v2(), TiffImagePlugin.ImageFileDirectory_v2()
first.tagtype.update({ARTIST: ASCII, XMP: BYTE, IPTC: UNDEFINED, EXIF: LONG})
first[ARTIST] = "Gr\u00fc\u00dfe".encode()
first[XMP] = b"<x:xmpmeta xmlns:x='adobe:ns:meta/'/>"
first[IPTC] = b"\x1c\x02\x5a\0\x07Hamburg"
first[EXIF] = 0
second[ARTIST] = "Second"
late = im.rotate(180)
late.encoderinfo = {"tiffinfo": second}
for path, compression in ("tagged.tif", "raw"), ("taggedzip.tif", "tiff_adobe_deflate"):
    im.save(path, save_all=True, append_images=[late], tiffinfo=first, compression=compression)
    data = bytearray(open(path, "rb").read())
    data += b"\0" * (len(data) % 2)
    order = "<" if data[:2] == b"II" else ">"
    for old, new in (((EXIF, LONG, 1, 0), (EXIF, LONG, 1, len(data))),
                     ((IPTC, UNDEFINED, 12), (IPTC, LONG, 3))):
        old, new = (struct.pack(order + "HHII"[:len(entry)], *entry) for entry in (old, new))
        assert data.count(old) == 1
        data = data.replace(old, new)
    date = b"2001:02:03 04:05:06\0"
    data += struct.pack(order + "HHHIII", 1, DATE_ORIGINAL, ASCII, len(date), len(data) + 18, 0)
    open(path, "wb").write(data + date)
EOF

# A PNG and an APNG with each kind of text chunk, XMP, an ICC profile stored as text, and a
# chunk after the image data.  Pillow writes every text chunk ahead of the image data, so
# that last one is spliced in by hand.
python3 -I - half.png text.png text-anim.png <<'EOF' || exit
import sys, zlib
from PIL import Image, PngImagePlugin
im = Image.open(sys.argv[1])
info = PngImagePlugin.PngInfo()
info.add_text("Title", "plain")
info.add_text("Comment", "squeezed", zip=True)
info.add_itxt("Description", "Gr\u00fc\u00dfe", lang="de", tkey="Beschreibung")
info.add_itxt("XML:com.adobe.xmp", "<x:xmpmeta xmlns:x='adobe:ns:meta/'/>")
info.add(b"zTXt", b"Raw profile type icc\0\0" + zlib.compress(b"\nicc\n4\n00000000\n"))
im.save(sys.argv[2], pnginfo=info)
im.save(sys.argv[3], pnginfo=info, save_all=True, append_images=[im.rotate(180)])
late = b"Late\0after the pixels"
chunk = len(late).to_bytes(4) + b"tEXt" + late + zlib.crc32(b"tEXt" + late).to_bytes(4)
for path in sys.argv[2:]:
    data = open(path, "rb").read()
    end = data.rindex(b"\0\0\0\0IEND")
    open(path, "wb").write(data[:end] + chunk + data[end:])
EOF
magick \( half.png -colorspace Gray \) \( half.png -negate \) mixed.tif
python3 -I - half.png apng.png stereo.mpo <<'EOF' || exit
import sys
from PIL import Image, ImageOps, PngImagePlugin
color = Image.open(sys.argv[1]).convert("RGBA")
faded = ImageOps.invert(color.convert("RGB")).convert("RGBA")
faded.putalpha(128)
color.save(sys.argv[2], save_all=True, append_images=[faded], duration=[100, 250], loop=2,
           disposal=PngImagePlugin.Disposal.OP_BACKGROUND, blend=PngImagePlugin.Blend.OP_OVER)
color.convert("RGB").save(sys.argv[3], save_all=True, append_images=[faded.convert("RGB")])
EOF

# Color images with more than 8 bits per channel, which Pillow would read as 8-bit, and two
# 8-bit images in the formats whose depth to_gray reads from the header.  magick may lack
# the JPEG 2000 or AVIF coder, and then the images it cannot write are left out.
magick half.png -depth 16 PNG48:deep.png
magick half.png -alpha set -depth 16 PNG64:deepa.png
magick half.png -depth 16 -compress zip deep.tif
magick half.png -depth 16 deep.ppm
magick half.png -depth 16 deep.sgi
magick half.png -colorspace Gray -alpha set -depth 16 graya16.png
for F in deep.jp2:12 deep.avif:10 shallow.jp2:8 shallow.avif:8
do
    magick half.png -depth "${F#*:}" "${F%:*}" 2>/dev/null || rm -f -- "${F%:*}"
done

# A lossy AVIF animation with alpha, made only if Pillow has AVIF
python3 -I - half.png anim.avif <<'EOF' || exit
import sys
from PIL import Image, ImageOps, features
if features.check("avif"):
    color = Image.open(sys.argv[1]).convert("RGBA")
    color.putalpha(Image.linear_gradient("L").resize(color.size))
    negated = ImageOps.invert(color.convert("RGB")).convert("RGBA")
    negated.putalpha(color.getchannel("A"))
    color.save(sys.argv[2], save_all=True, append_images=[negated], duration=[100, 200])
EOF

cp plain.jpg 'jpg:photo.jpg'
cp plain.jpg 'pct%d.jpg'
cp color.png 'frame%d.png'
cp color.png 'sp ace.png'
cp color.png 'scan[1].png'
cp -- color.png -dash.png
touch -d 2001-01-01 color.png
magick wizard: ../a/x.png
magick wizard: -negate ../b/x.png

# An image that takes long enough to convert that a signal can arrive mid-conversion
pillow 'Image.effect_noise((4000, 4000), 64).convert("RGB").save(sys.argv[1])' slow.png

# QOI has no gray mode, so its images are RGB or RGBA.
magick color.png color.qoi
magick rgba.png rgba.qoi

# A PNG whose image data runs on into a chunk of an invalid type, which Pillow opens but
# raises SyntaxError on while it decodes the pixels
python3 -I - color.png broken.png <<'EOF'
import struct, sys, zlib
data = open(sys.argv[1], "rb").read()
out, pos = bytearray(data[:8]), 8
while pos < len(data):
    size, kind = struct.unpack(">I4s", data[pos:pos + 8])
    body = data[pos + 8:pos + 8 + size]
    parts = [(kind, body)]
    if kind == b"IDAT":
        parts = [(b"IDAT", body[:size // 2]), (b"\x03\x1f\x07\xa4", body[size // 2:])]
    for kind, body in parts:
        out += struct.pack(">I", len(body)) + kind + body
        out += struct.pack(">I", zlib.crc32(kind + body))
    pos += 12 + size
open(sys.argv[2], "wb").write(out)
EOF
cd .. || exit

#################### References

# A check never compares a PGM written by magick.  The PGM writer converts any image to gray,
# so it cannot tell a real conversion from "-set colorspace", which only relabels an image.
djpeg -grayscale -pnm in/plain.jpg > ref/plain.y.pgm
magick in/color.png -colorspace Gray ref/color.gray.png
magick in/cmyk.jpg -colorspace Gray ref/cmyk.gray.miff
magick in/rgb.jpg -colorspace Gray ref/rgb.gray.jpg
magick in/rgb-ids.jpg -colorspace Gray ref/rgb-ids.gray.jpg
magick in/rgb-adobe.jpg -colorspace Gray ref/rgb-adobe.gray.jpg
magick in/lab.tif -channel R -separate ref/lab.L.tif
magick in/ycbcr.tif -colorspace YCbCr -channel R -separate ref/ycbcr.Y.png
for F in anim.gif restore.gif anim.webp pages.tif mixed.tif lossless.webp lossless-anim.webp
do
    magick "in/${F}" -colorspace Gray "ref/${F}.gray.miff"
done

#################### Checks

check "rmse_under passes for an image compared with itself" \
    rmse_under 0.0002 in/color.png in/color.png
check "rmse_under fails for a missing image" fails rmse_under 0.0002 in/color.png in/missing.png
for HELPER in has_alpha no_alpha has_icc no_icc
do
    check "${HELPER} fails for a missing image" fails "$HELPER" in/missing.png
done

INPUTS=(color.png gray.png gray16.png rgba.png t.gif lab.tif icc.jpg plain.jpg exif.jpg
    iccexif.jpg cmyk.jpg rgb.jpg rgb-ids.jpg rgb-adobe.jpg 'jpg:photo.jpg' 'pct%d.jpg'
    'frame%d.png' 'sp ace.png' 'scan[1].png' -dash.png anim.gif restore.gif anim.webp pages.tif
    mixed.tif graya16.png icc.tif masked.bmp unmasked.bmp zeroed.bmp ycbcr.tif apng.png
    stereo.mpo lossless.webp lossless-anim.webp text.png text-anim.png
    zip.tif tagged.tif taggedzip.tif meta.jpg metacmyk.jpg meta.png meta.webp)
[[ -f in/anim.avif ]] && INPUTS+=(anim.avif)
RUN=(python3 "$PY")
O=out

(cd in && "${RUN[@]}" -p -t "../${O}" -- "${INPUTS[@]}")
check "converts every input and exits 0" test "$?" -eq 0

check "copies a gray PNG byte for byte" cmp in/gray.png "${O}/gray.gray.png"
check "copies a 16-bit gray PNG byte for byte" \
    cmp in/gray16.png "${O}/gray16.gray.png"
check "copies a 16-bit gray PNG with alpha byte for byte" \
    cmp in/graya16.png "${O}/graya16.gray.png"
check "converts a color PNG to Rec709 luma" \
    rmse_under 0.0002 ref/color.gray.png "${O}/color.gray.png"
check "keeps the alpha of an RGBA PNG" same_alpha in/rgba.png "${O}/rgba.gray.png"
check "keeps the transparency of a GIF" has_alpha "${O}/t.gray.gif"
check "keeps the alpha of a BMP whose header masks it" \
    same_alpha in/masked.bmp "${O}/masked.gray.bmp"
check "keeps the alpha in the fourth byte of an unmasked 32-bit BMP" \
    same_alpha in/unmasked.bmp "${O}/unmasked.gray.bmp"
check "leaves a 32-bit BMP opaque when every fourth byte is 0" \
    no_alpha "${O}/zeroed.gray.bmp"
check "extracts the L channel of a Lab TIFF" \
    same_pixels ref/lab.L.tif "${O}/lab.gray.tif"
check "gives an RGB-stored JPEG Rec709 luma" \
    rmse_under 0.003 ref/rgb.gray.jpg "${O}/rgb.gray.jpg"
check "gives Rec709 luma to a JPEG known as RGB by its IDs" \
    rmse_under 0.003 ref/rgb-ids.gray.jpg "${O}/rgb-ids.gray.jpg"
check "gives Rec709 luma to a JPEG known as RGB by its Adobe marker" \
    rmse_under 0.003 ref/rgb-adobe.gray.jpg "${O}/rgb-adobe.gray.jpg"
check "converts a CMYK JPEG to gray" is_gray "${O}/cmyk.gray.jpg"
check "matches magick -colorspace Gray for a CMYK JPEG within 0.01" \
    rmse_under 0.01 ref/cmyk.gray.miff "${O}/cmyk.gray.jpg"
check "keeps a JPEG's EXIF orientation" oriented "${O}/exif.gray.jpg" RightTop
check "keeps the orientation of a JPEG with ICC" \
    oriented "${O}/iccexif.gray.jpg" RightTop
check "drops the RGB ICC profile from a JPEG" no_icc "${O}/iccexif.gray.jpg"
check "drops the RGB ICC profile from a TIFF" no_icc "${O}/icc.gray.tif"
for F in meta metacmyk
do
    check "keeps the metadata and quantization table of ${F}.jpg" \
        same_info "in/${F}.jpg" "${O}/${F}.gray.jpg" exif xmp dpi comment progressive qtable
done
check "keeps the EXIF and resolution of a PNG" \
    same_info in/meta.png "${O}/meta.gray.png" exif dpi
check "keeps the EXIF and XMP of a WebP" \
    same_info in/meta.webp "${O}/meta.gray.webp" exif xmp
check "keeps the compression of a TIFF" \
    same_info in/zip.tif "${O}/zip.gray.tif" compression
check "the tagged TIFF test input holds an artist, a date, XMP, and IPTC" \
    grep -qz 'Grüße.*Second.*2001:02:03 04:05:06.*xmpmeta.*' <(tiff_tags in/tagged.tif)
for F in tagged taggedzip
do
    check "keeps the tags of each page of ${F}.tif" \
        same_tiff_tags "in/${F}.tif" "${O}/${F}.gray.tif"
done
check "gives the output the input's mtime with -p" \
    same_mtime in/color.png "${O}/color.gray.png"
check "writes frame%d.gray.png literally" test -f "${O}/frame%d.gray.png"
check "does not expand frame%d into frame0" test ! -e "${O}/frame0.gray.png"
check "handles a space in a name" test -f "${O}/sp ace.gray.png"
check "handles brackets in a name" test -f "${O}/scan[1].gray.png"
check "handles a name that starts with a dash" test -f "${O}/-dash.gray.png"
check "handles a colon in a name" test -f "${O}/jpg:photo.gray.jpg"

check "converts every frame of a GIF that clears to transparent" \
    frames_under 0.0002 ref/anim.gif.gray.miff "${O}/anim.gray.gif"
check "keeps the frame delays of a GIF" same_delays in/anim.gif "${O}/anim.gray.gif"
check "keeps the loop count of a GIF" same_loop in/anim.gif "${O}/anim.gray.gif"
check "converts every frame of a GIF that restores the previous frame" \
    frames_under 0.0002 ref/restore.gif.gray.miff "${O}/restore.gray.gif"
check "converts every frame of an animated WebP" \
    frames_under 0.01 ref/anim.webp.gray.miff "${O}/anim.gray.webp"
check "keeps the frame delays of a WebP" \
    same_delays in/anim.webp "${O}/anim.gray.webp"
check "converts every page of a TIFF" \
    frames_under 0.002 ref/pages.tif.gray.miff "${O}/pages.gray.tif"
check "converts a TIFF whose first page is already gray" \
    frames_under 0.002 ref/mixed.tif.gray.miff "${O}/mixed.gray.tif"

printf 'marker' > "${O}/color.gray.png"
(cd in && "${RUN[@]}" -t "../${O}" color.png 2>/dev/null)
check "leaves an existing output alone by default and exits 0" \
    test "$?" -eq 0 -a "$(cat "${O}/color.gray.png")" == marker
(cd in && "${RUN[@]}" -f -t "../${O}" color.png)
check "overwrites an existing output with -f" is_gray "${O}/color.gray.png"

"${RUN[@]}" -t "${O}-coll" a/x.png b/x.png 2>/dev/null
check "exits 1 when two inputs would write one output" test "$?" -eq 1
magick a/x.png -colorspace Gray "${WORK}/x-gray.miff"
check "keeps the first input's output on a collision" \
    rmse_under 0.0002 "${O}-coll/x.gray.png" "${WORK}/x-gray.miff"

P="${O}-rerun"
mkdir -p "$P"
cp a/x.png "${P}/x.png"
cp b/x.png "${P}/x.gray.png"
"${RUN[@]}" "${P}/x.png" "${P}/x.gray.png" 2>/dev/null
check "exits 0 when it skips an input named as an output" test "$?" -eq 0
check "leaves alone an input named as an output" cmp b/x.png "${P}/x.gray.png"
check "does not convert an input named as an output" test ! -e "${P}/x.gray.gray.png"
"${RUN[@]}" -f "${P}/x.png" "${P}/x.gray.png" 2>/dev/null
check "with -f, exits 0 when an input is named as an output" test "$?" -eq 0
check "with -f, replaces an output that was also named as an input" \
    rmse_under 0.0002 "${P}/x.gray.png" "${WORK}/x-gray.miff"
check "with -f, still does not convert an input named as an output" \
    test ! -e "${P}/x.gray.gray.png"

"${RUN[@]}" -t "${O}-err" in/noext in/missing.png in/color.png 2>/dev/null
check "exits 1 for a missing file or a name without an extension" \
    test "$?" -eq 1
check "still converts the other inputs after an error" \
    test -f "${O}-err/color.gray.png"

check "-h exits 0" "${RUN[@]}" -h
check "--help exits 0" "${RUN[@]}" --help

"${RUN[@]}" --target-directory="${O}-long" --preserve-mtime in/color.png
check "accepts --target-directory=DIRECTORY" test -f "${O}-long/color.gray.png"
check "accepts --preserve-mtime" \
    same_mtime in/color.png "${O}-long/color.gray.png"
printf 'marker' > "${O}-long/color.gray.png"
"${RUN[@]}" --force --target-directory "${O}-long" in/color.png
check "accepts --force and --target-directory DIRECTORY" \
    is_gray "${O}-long/color.gray.png"
"${RUN[@]}" in/color.png -t "${O}-after"
check "accepts an option after a file name" test -f "${O}-after/color.gray.png"
check "rejects the old -d option" fails "${RUN[@]}" -d "${O}-old" in/color.png
check "rejects the old -n option" fails "${RUN[@]}" -n -t "${O}-old" in/color.png

# Symlinks as inputs, as the target directory, and in place of an output file
S="${O}-sym"
mkdir -p "${S}/dir"
cp in/color.png in/gray.png "${S}/"
touch -d 2001-01-01 "${S}/color.png"
cp "${S}/color.png" "${S}/keep.png"
ln -s color.png "${S}/link.png"
ln -s dir "${S}/dirlink"

"${RUN[@]}" -p "${S}/link.png"
check "converts a symlinked input" is_gray "${S}/link.gray.png"
check "gives -p the times of a symlinked input's target" \
    same_mtime "${S}/color.png" "${S}/link.gray.png"
"${RUN[@]}" -t "${S}/dirlink" "${S}/color.png"
check "writes into a symlinked target directory" test -f "${S}/dir/color.gray.png"

printf 'victim' > "${S}/victim.txt"
ln -s victim.txt "${S}/color.gray.png"
"${RUN[@]}" "${S}/color.png" 2>/dev/null
check "leaves an output symlink alone by default" test -L "${S}/color.gray.png"
"${RUN[@]}" -f "${S}/color.png"
check "with -f, replaces an output symlink with a file" \
    test -f "${S}/color.gray.png" -a ! -L "${S}/color.gray.png"
check "with -f, leaves the symlink's target alone" \
    test "$(cat "${S}/victim.txt")" == victim

rm "${S}/color.gray.png"
ln -s color.png "${S}/color.gray.png"
"${RUN[@]}" -f "${S}/color.png"
check "with -f, leaves the input alone when the output links to it" \
    cmp "${S}/color.png" "${S}/keep.png"
ln -s gray.png "${S}/gray.gray.png"
"${RUN[@]}" -f "${S}/gray.png"
check "with -f, copies a gray input over a symlink to itself" \
    test -f "${S}/gray.gray.png" -a ! -L "${S}/gray.gray.png"
check "leaves that gray input alone" cmp in/gray.png "${S}/gray.png"

rm "${S}/color.gray.png"
ln -s nowhere.png "${S}/color.gray.png"
"${RUN[@]}" "${S}/color.png" 2>/dev/null
check "treats a dangling output symlink as existing" \
    test -L "${S}/color.gray.png" -a ! -e "${S}/nowhere.png"
"${RUN[@]}" -f "${S}/color.png"
check "with -f, replaces a dangling symlink without creating its target" \
    test -f "${S}/color.gray.png" -a ! -L "${S}/color.gray.png" -a ! -e "${S}/nowhere.png"

# Output modes on the convert, copy, and JPEG paths
M="${O}-mode"
mkdir -p "$M"
cp in/color.png in/gray.png in/plain.jpg "${M}/"
chmod 640 "${M}/color.png" "${M}/gray.png" "${M}/plain.jpg"
(umask 022 && "${RUN[@]}" "${M}/color.png" "${M}/gray.png" "${M}/plain.jpg")
for F in color.gray.png gray.gray.png plain.gray.jpg
do
    check "gives ${F} the input's mode" test "$(stat -c %a "${M}/${F}")" == 640
done
cp in/color.png "${M}/open.png"
chmod 666 "${M}/open.png"
(umask 027 && "${RUN[@]}" "${M}/open.png")
check "masks the input's mode with the umask" \
    test "$(stat -c %a "${M}/open.gray.png")" == 640

check "re-encodes a JPEG's Y channel within 0.001" \
    rmse_under 0.001 ref/plain.y.pgm "${O}/plain.gray.jpg"
cp in/plain.jpg in/x.jpg_large
python3 "$PY" -t "$O" in/x.jpg_large 2>/dev/null
check "writes JPEG data for an unknown extension" \
    test "$(magick identify -format %m "${O}/x.gray.jpg_large" 2>/dev/null)" == JPEG

check "converts every frame of an APNG and keeps its alpha and timing" \
    pillow_frames_under 1 in/apng.png "${O}/apng.gray.png"
check "converts every image of an MPO" pillow_frames_under 12 in/stereo.mpo \
    "${O}/stereo.gray.mpo"

check "declares a BMP's alpha in a header that Pillow reads" \
    test "$(pillow_mode "${O}/unmasked.gray.bmp")" == RGBA

# Running declare_bmp_alpha on a header it already declared must leave the file alone.
cp "${O}/unmasked.gray.bmp" twice.bmp
python3 -I -c 'import runpy, sys
runpy.run_path(sys.argv[1])["declare_bmp_alpha"](sys.argv[2])' "$PY" twice.bmp
check "leaves a BMP header alone unless it is Pillow's 40-byte one" \
    cmp "${O}/unmasked.gray.bmp" twice.bmp

if [[ -f in/anim.avif ]]
then
    check "writes a lossy AVIF animation with alpha lossless" \
        pillow_frames_under 0 in/anim.avif "${O}/anim.gray.avif"
else
    skip "writes a lossy AVIF animation with alpha lossless" "Pillow lacks AVIF"
fi

check "copies every text chunk of a PNG unchanged" \
    same_text in/text.png "${O}/text.gray.png"
check "copies every text chunk of an APNG unchanged" \
    same_text in/text-anim.png "${O}/text-anim.gray.png"
check "drops a PNG text chunk that holds an ICC profile" \
    fails grep -q 'Raw profile type icc' <(text_chunks "${O}/text.gray.png")
check "the PNG text test input holds an ICC profile as text and a chunk after the data" \
    grep -q "Raw profile type icc.*Late" <(text_chunks in/text.png | tr '\n' ' ')

# A lossy WebP lands about 0.004 from its reference, so these limits fail one.
check "keeps a lossless WebP with alpha lossless" \
    rmse_under 0.0002 ref/lossless.webp.gray.miff "${O}/lossless.gray.webp"
check "keeps every frame of a lossless animated WebP lossless" \
    frames_under 0.0002 ref/lossless-anim.webp.gray.miff "${O}/lossless-anim.gray.webp"
check "writes a lossy WebP animation lossless" \
    pillow_frames_under 0 in/anim.webp "${O}/anim.gray.webp"
python3 "$PY" -t out-exact in/hidden.webp
check "keeps the gray under a fully transparent pixel of a WebP" pillow '
im = Image.open(sys.argv[1]).convert("RGBA")
assert im.getpixel((0, 0)) == (90, 90, 90, 0)' out-exact/hidden.gray.webp

# big.png is a color image of 196,000,000 pixels in a file of a few hundred kilobytes.
python3 -I -c 'from PIL import Image
Image.MAX_IMAGE_PIXELS = None
Image.new("P", (14000, 14000)).save("in/big.png")'
python3 "$PY" -t out-bomb in/big.png in/color.png 2>/dev/null
check "exits 1 for an image over the default --max-pixels" test "$?" -eq 1
check "writes no output for an image over --max-pixels" test ! -e out-bomb/big.gray.png
check "still converts the next input after an image over --max-pixels" \
    test -f out-bomb/color.gray.png
python3 "$PY" --max-pixels=5000 -t out-pixels in/anim.gif 2>/dev/null
check "counts every frame against --max-pixels" \
    test "$?" -eq 1 -a ! -e out-pixels/anim.gray.gif
python3 "$PY" --max-pixels=1 -t out-pixels in/gray.png
check "copies a gray image over --max-pixels" cmp in/gray.png out-pixels/gray.gray.png
python3 "$PY" --max-pixels=0 -t out-pixels in/color.png
check "sets no limit with --max-pixels=0" is_gray out-pixels/color.gray.png
check "rejects a negative --max-pixels" fails python3 "$PY" --max-pixels=-1 in/color.png

# ImageMagick converts a YCbCr TIFF to sRGB as it reads it, so its reference Y is rebuilt
# from RGB.  That differs from the stored Y by rounding only, but from Rec709 luma by 0.005.
check "extracts the Y channel of a YCbCr TIFF" \
    rmse_under 0.002 ref/ycbcr.Y.png "${O}/ycbcr.gray.tif"

python3 "$PY" -t out-psd in/color.psd in/color.png 2>/dev/null
check "exits 1 for a PSD, which Pillow cannot write" test "$?" -eq 1
check "writes no output for a PSD" test ! -e out-psd/color.gray.psd
check "still converts the next input after a PSD" test -f out-psd/color.gray.png

python3 "$PY" -t out-qoi in/color.qoi in/rgba.qoi
check "converts a QOI and exits 0" test "$?" -eq 0
check "writes a QOI of gray pixels" has_gray_pixels out-qoi/color.gray.qoi
check "matches magick -colorspace Gray in a QOI within 0.0002" \
    rmse_under 0.0002 ref/color.gray.png out-qoi/color.gray.qoi
check "keeps the alpha of an RGBA QOI" same_alpha in/rgba.qoi out-qoi/rgba.gray.qoi
check "writes the RGBA QOI as gray" has_gray_pixels out-qoi/rgba.gray.qoi

# icons.ico holds a 16x16 icon of its own beside the 48x48 one, and icons.icns holds every
# size that Pillow writes into one.  one.icns holds a 128x128 PNG alone, which Pillow cannot
# write, so it is built by hand.
magick in/half.png -resize '48x48!' \( in/half.png -resize '16x16!' -negate \) in/icons.ico
magick in/half.png -resize '48x48!' in/one.ico
python3 -I -c 'from PIL import Image; Image.open("in/half.png").save("in/icons.icns")'
python3 -I -c 'import io, struct, sys
from PIL import Image
png = io.BytesIO()
Image.open(sys.argv[1]).resize((128, 128)).save(png, "PNG")
entry = b"ic07" + struct.pack(">I", 8 + len(png.getvalue())) + png.getvalue()
open(sys.argv[2], "wb").write(b"icns" + struct.pack(">I", 8 + len(entry)) + entry)' \
    in/half.png in/one.icns
check "the single-size ICNS test input holds one size" pillow '
assert Image.open(sys.argv[1]).info["sizes"] == [(128, 128, 1)]' in/one.icns
python3 "$PY" -t out-icon in/icons.ico in/icons.icns in/one.ico in/one.icns in/color.png \
    2>/dev/null
check "exits 1 for an icon of more than one size" test "$?" -eq 1
check "refuses an ICO of more than one size" test ! -e out-icon/icons.gray.ico
check "refuses an ICNS of more than one size" test ! -e out-icon/icons.gray.icns
check "refuses a color ICNS of one size" test ! -e out-icon/one.gray.icns
check "keeps the one size of a single-size ICO" \
    test "$(magick identify -format '%wx%h,' out-icon/one.gray.ico)" == 48x48,
check "still converts the next input after an icon" test -f out-icon/color.gray.png

ERR=$(python3 "$PY" -t out-broken in/broken.png in/color.png 2>&1)
check "exits 1 for a PNG that Pillow cannot decode" test "$?" -eq 1
check "names the exception that PNG raised" \
    test "$ERR" == "in/broken.png: SyntaxError: broken PNG file (chunk b'\\x03\\x1f\\x07\\xa4')"
check "writes no output for that PNG" test ! -e out-broken/broken.gray.png
check "still converts the next input after that PNG" test -f out-broken/color.gray.png

DEEP=(deep.png deepa.png deep.tif deep.ppm deep.sgi)
SHALLOW=()
for F in deep.jp2 deep.avif shallow.jp2 shallow.avif
do
    if [[ -f "in/${F}" ]]
    then
        if [[ "$F" == deep.* ]]; then DEEP+=("$F"); else SHALLOW+=("$F"); fi
    else
        skip "handles the depth of ${F}" "magick cannot write ${F##*.}"
    fi
done
(cd in && python3 "$PY" -t ../out-deep -- "${DEEP[@]}" "${SHALLOW[@]}" color.png \
    2>/dev/null)
check "exits 1 for a color image deeper than 8 bits" test "$?" -eq 1
for F in "${DEEP[@]}"
do
    check "refuses ${F}, which has more than 8 bits per channel" \
        test ! -e "out-deep/${F%.*}.gray.${F##*.}"
done
for F in "${SHALLOW[@]}"
do
    check "converts ${F}, which has 8 bits per channel" \
        has_gray_pixels "out-deep/${F%.*}.gray.${F##*.}"
done
check "still converts the next input after a deep image" \
    test -f out-deep/color.gray.png

check "the ICC test input has an ICC profile" has_icc in/iccexif.jpg
check "the ICC test TIFF has an ICC profile" has_icc in/icc.tif

# Start converting in/slow.png, send it the signal named $1 once its temporary file appears,
# and succeed when it exits with 128 plus the signal's number and leaves no temporary file.
# Bash starts a background command with SIGINT ignored, so env restores its default action.
interrupted_cleanly()
{
    local DIR="${O}-sig${1}" PID STATUS TRIES=0
    mkdir -p "$DIR"
    env --default-signal=INT "${RUN[@]}" -t "$DIR" in/slow.png &
    PID=$!
    until [[ -n "$(find "$DIR" -name '.to_gray.*')" ]] || ((++TRIES > 1000))
    do
        sleep 0.01
    done
    kill -s "${1}" "$PID"
    wait "$PID"
    STATUS=$?
    [[ "$STATUS" -eq $((128 + $(kill -l "${1}"))) ]] &&
        [[ -z "$(find "$DIR" -name '.to_gray.*')" ]]
}
for SIG in HUP INT TERM
do
    check "removes its temporary file on SIG${SIG}" interrupted_cleanly "$SIG"
done

# Python discards an exception raised inside a weakref callback, so a handler that only raises
# one would lose a signal that arrives there.
python3 -I -c 'import os, runpy, signal, sys, weakref
signal.signal(signal.SIGTERM, runpy.run_path(sys.argv[1])["exit_on_signal"])
class Dying: pass
dying = Dying()
ref = weakref.ref(dying, lambda _: os.kill(os.getpid(), signal.SIGTERM))
del dying' "$PY" 2> /dev/null &
wait "$!" 2> /dev/null
check "ends on a SIGTERM that arrives inside a weakref callback" test "$?" -eq 143

# Send SIGHUP during a conversion started with that signal ignored, as nohup starts one.
survives_ignored_hup()
{
    local DIR="${O}-nohup" PID TRIES=0
    mkdir -p "$DIR"
    env --ignore-signal=HUP "${RUN[@]}" -t "$DIR" in/slow.png &
    PID=$!
    until [[ -n "$(find "$DIR" -name '.to_gray.*')" ]] || ((++TRIES > 1000))
    do
        sleep 0.01
    done
    kill -s HUP "$PID"
    wait "$PID" && [[ -f "${DIR}/slow.gray.png" ]]
}
check "finishes despite a SIGHUP that it was started to ignore" survives_ignored_hup

check "leaves no temporary file behind, even after an error" \
    test -z "$(find . -name '.to_gray.*')"

#################### Canaries

canary "Pillow reads a 16-bit PNG as 8-bit" "frame_bits" \
    test "$(pillow_mode in/deep.png)" == RGB
canary "Pillow opens a 16-bit PNG of gray and alpha as RGBA" "the rawmode test in is_gray" \
    test "$(pillow_mode in/graya16.png)" == RGBA
for F in deep.jp2 deep.avif
do
    if [[ -f "in/${F}" ]]
    then
        canary "Pillow reads a deep ${F##*.} as 8-bit" "header_bits" \
            test "$(pillow_mode "in/${F}")" == RGB
    fi
done
canary "Pillow writes no PNG text that it is not given as PngInfo" "png_text" pillow '
src = Image.open(sys.argv[1])
out = io.BytesIO()
src.save(out, "PNG")
assert not Image.open(out).info' in/text.png
canary "Pillow's PNG writer ignores xmp" "png_text, which would then copy XMP twice" pillow '
out = io.BytesIO()
Image.new("L", (4, 4)).save(out, "PNG", xmp=b"<x/>")
assert "xmp" not in Image.open(out).info'
canary "Pillow does not say whether a WebP is lossless" "lossless for every WebP" pillow '
assert "lossless" not in Image.open(sys.argv[1]).info' in/lossless.webp
canary "Pillow's animated WebP writer ignores exact" "the note on animated WebP in to_gray" \
    pillow '
frame = Image.new("LA", (4, 4), (90, 0))
out = io.BytesIO()
frame.save(out, "WEBP", save_all=True, append_images=[frame], lossless=True, exact=True)
assert Image.open(out).convert("RGBA").getpixel((0, 0))[0] != 90'
if [[ -f in/anim.avif ]]
then
    canary "Pillow does not say whether an AVIF is lossless" "quality=100 for every AVIF" \
        pillow 'assert "lossless" not in Image.open(sys.argv[1]).info' in/anim.avif
fi
canary "Pillow reads the fourth byte of an unmasked 32-bit BMP as padding" "bmp_alpha" \
    test "$(pillow_mode in/unmasked.bmp)" == RGB
canary "Pillow writes RGBA BMP under the 40-byte header" "declare_bmp_alpha" pillow '
out = io.BytesIO()
Image.new("RGBA", (4, 4)).save(out, "BMP")
assert out.getvalue()[14:18] == (40).to_bytes(4, "little")'
canary "Pillow's BMP writer has no LA" "the LA conversion for BMP" pillow '
try:
    Image.new("LA", (4, 4)).save(io.BytesIO(), "BMP")
except OSError:
    pass
else:
    raise AssertionError'
canary "Pillow's GIF writer drops the alpha of LA" "the LA conversion for GIF" pillow '
out = io.BytesIO()
Image.new("LA", (4, 4), (100, 0)).save(out, "GIF")
assert "transparency" not in Image.open(out).info'
canary "Pillow's QOI writer has no L or LA" "the RGB conversion for QOI" pillow '
for mode in ("L", "LA"):
    try:
        Image.new(mode, (4, 4)).save(io.BytesIO(), "QOI")
    except ValueError:
        pass
    else:
        raise AssertionError'
canary "Pillow refuses quality=keep on a converted JPEG" "the qtables copy" pillow '
try:
    Image.open(sys.argv[1]).convert("L").save(io.BytesIO(), "JPEG", quality="keep")
except ValueError:
    pass
else:
    raise AssertionError' in/plain.jpg
canary "Pillow drafts an RGB-stored JPEG to gray without failing" "stores_y" pillow '
im = Image.open(sys.argv[1])
im.draft("L", im.size)
assert im.mode == "L"' in/rgb.jpg
canary "Pillow's TIFF writer takes the source's ICC from a converted image" \
    "the icc_profile pop" pillow '
out = io.BytesIO()
Image.open(sys.argv[1]).convert("L").save(out, "TIFF")
assert "icc_profile" in Image.open(out).info' in/icc.tif
canary "Pillow numbers the frames of a PSD from 1" "the separate open in survey" pillow '
try:
    Image.open(sys.argv[1]).seek(0)
except EOFError:
    pass
else:
    raise AssertionError' in/color.psd

printf '\n%d check(s) failed.\n' "$FAILURES"
(( STALE == 0 )) || printf '%d workaround(s) may be stale.\n' "$STALE"
(( FAILURES == 0 ))
