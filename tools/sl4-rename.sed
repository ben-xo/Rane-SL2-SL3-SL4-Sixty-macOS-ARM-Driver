# The renames that turn an SL 4 driver file into this repository's version of it (docs/UPSTREAM.md):
#   sed -E -f tools/sl4-rename.sed <SL 4 file> > <file here>
# Only identifiers, names and paths change. Prose naming the SL 4 is left alone: the commits that adapt
# the code to the Sixty-series mixers change it where the behaviour changes.
s/SL4Device/SixtyDevice/g
s/SL4Status/SixtyStatus/g
s/SL4Passthrough/SixtyPassthrough/g
s/SL4Api/SixtyApi/g
s/kSL4Prop/kSixtyProp/g
s/SL4_/SIXTY_/g
s/docs\/SL4-/docs\/SIXTY-/g
s/\[SL4\]/[SIXTY]/g
s/find_sl4_service/find_sixty_service/g
s/'sl4([hiqsm])'/'six\1'/g
s/\bsl4([hiqsm])\b/six\1/g
s/sl4(flash|panel|dump|dbg|apitest)/sixty\1/g
s/install-sl4\.sh/install-sixty.sh/g
s/com\.rane\.sl4/com.rane.sixty/g
s/io\.github\.pepeleedj\.sl4/io.github.ben-xo.sixty/g
s/io\.github\.pepeleedj/io.github.ben-xo/g
s/com\.pepelee\.ranesl4\./io.github.ben-xo.ranesixty./g
