# testids.awk: find requirement ids cited in test sources.
#
#   awk -v codes='CART|CHK' -v OFS="$US" -f testids.awk FILE...
#
# An id is a known domain code, "-" or "_", then three or more digits, in any letter case:
# CART-001, cart_001 (Python test_cart_001_adds_line), "CART-001: adds a line". The character
# before it must not be a letter, digit or "-" (so UC-CART-001 is not a requirement id) and the
# character after it must not be a letter.
# Output: ID (upper case, with "-"), FILENAME, line number.

BEGIN { re = "(" tolower(codes) ")[-_][0-9][0-9][0-9][0-9]*" }
{
  low = tolower($0); s = low; base = 0
  while (match(s, re)) {
    st = base + RSTART; len = RLENGTH
    pre = (st > 1) ? substr(low, st - 1, 1) : ""
    post = substr(low, st + len, 1)
    if (pre !~ /[a-z0-9-]/ && post !~ /[a-z]/) {
      id = toupper(substr($0, st, len)); gsub(/_/, "-", id)
      print id, FILENAME, FNR
    }
    base = st + len - 1
    s = substr(low, base + 1)
  }
}
