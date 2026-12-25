#include "point.h"

const int ORIGIN_X = 0;

point_t point_make(int x, int y) {
  point_t p = { x, y };
  return p;
}

static int point_norm2(point_t p) { return SQUARE(p.x) + SQUARE(p.y); }
