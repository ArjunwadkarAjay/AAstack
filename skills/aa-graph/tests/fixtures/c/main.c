#include <stdio.h>
#include "util/str.h"
#include "model/point.h"

/// Program entry.
int main(void) {
  char *s = str_dup("hi");
  point_t p = point_make(1, 2);
  printf("%s %d\n", s, p.x);
  return 0;
}
