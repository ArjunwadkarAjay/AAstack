#ifndef UTIL_STR_H
#define UTIL_STR_H
#include <stddef.h>
#define STR_MAX 256
/** Duplicate a string. */
char *str_dup(const char *s);
size_t str_len(const char *s);
#endif
