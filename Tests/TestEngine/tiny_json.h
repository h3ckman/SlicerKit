// SPDX-License-Identifier: MPL-2.0
/*
 * tiny_json.h: a small JSON reader for SKTestEngine's input documents.
 *
 * Parses a complete UTF-8 document into a tree; enough for the options and job
 * documents SlicerKit sends. Not a general-purpose library: no streaming, no
 * duplicate-key handling (the first key wins), nesting limited to 64 levels.
 */
#ifndef SK_TINY_JSON_H
#define SK_TINY_JSON_H

#include <stddef.h>

typedef enum tj_type {
    TJ_NULL,
    TJ_BOOL,
    TJ_NUMBER,
    TJ_STRING,
    TJ_ARRAY,
    TJ_OBJECT
} tj_type;

typedef struct tj_value {
    tj_type type;
    int boolean;               /* TJ_BOOL */
    double number;             /* TJ_NUMBER */
    char *string;              /* TJ_STRING, NUL-terminated UTF-8 */
    struct tj_value *items;    /* TJ_ARRAY elements, TJ_OBJECT member values */
    char **keys;               /* TJ_OBJECT member names, parallel to items */
    size_t count;              /* TJ_ARRAY, TJ_OBJECT */
} tj_value;

/* Parses text into *out. Returns 0 on success; on failure returns -1 and leaves a
 * short reason in error (which may be NULL). Free the result with tj_free. */
int tj_parse(const char *text, tj_value *out, char *error, size_t error_size);
void tj_free(tj_value *value);

/* The member named key of an object, or NULL (also when value isn't an object). */
const tj_value *tj_get(const tj_value *object, const char *key);
/* The string of a TJ_STRING value, or NULL. */
const char *tj_string(const tj_value *value);
/* A number from a TJ_NUMBER, or from a TJ_STRING that holds one (resolved engine
 * configs keep values as strings). Returns 0 and sets *out on success, else -1. */
int tj_number(const tj_value *value, double *out);

#endif /* SK_TINY_JSON_H */
