#include "str.h"
#include <stdlib.h>
#include <string.h>

static int calls = 0;

/** Length of s. */
size_t str_len(const char *s) { calls++; return strlen(s); }

/** Duplicate a string. */
char *str_dup(const char *s) {
  size_t n = str_len(s);
  char *p = malloc(n + 1);
  memcpy(p, s, n + 1);
  return p;
}
