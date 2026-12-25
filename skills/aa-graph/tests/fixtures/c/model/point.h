#ifndef MODEL_POINT_H
#define MODEL_POINT_H
/** A 2D point. */
typedef struct point {
  int x;
  int y;
} point_t;

enum color { RED, GREEN, BLUE };
typedef int coord_t;
#define SQUARE(v) ((v) * (v))
point_t point_make(int x, int y);
#endif
