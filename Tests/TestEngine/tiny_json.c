// SPDX-License-Identifier: MPL-2.0
/* tiny_json.c: see tiny_json.h. */
#include "tiny_json.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>

enum { TJ_MAX_DEPTH = 64 };

typedef struct tj_parser {
    const char *cursor;
    const char *failure;
} tj_parser;

static int tj_fail(tj_parser *parser, const char *reason) {
    if (parser->failure == NULL) {
        parser->failure = reason;
    }
    return -1;
}

static void tj_skip_space(tj_parser *parser) {
    while (*parser->cursor == ' ' || *parser->cursor == '\t' ||
           *parser->cursor == '\n' || *parser->cursor == '\r') {
        parser->cursor++;
    }
}

/* A growable byte buffer for strings. */
typedef struct tj_buffer {
    char *bytes;
    size_t length;
    size_t capacity;
} tj_buffer;

static int tj_buffer_push(tj_buffer *buffer, char byte) {
    if (buffer->length + 1 >= buffer->capacity) {
        size_t capacity = buffer->capacity ? buffer->capacity * 2 : 32;
        char *bytes = realloc(buffer->bytes, capacity);
        if (bytes == NULL) {
            return -1;
        }
        buffer->bytes = bytes;
        buffer->capacity = capacity;
    }
    buffer->bytes[buffer->length++] = byte;
    buffer->bytes[buffer->length] = '\0';
    return 0;
}

static int tj_hex4(const char *text, unsigned *out) {
    unsigned value = 0;
    for (int i = 0; i < 4; i++) {
        char c = text[i];
        value <<= 4;
        if (c >= '0' && c <= '9') {
            value |= (unsigned)(c - '0');
        } else if (c >= 'a' && c <= 'f') {
            value |= (unsigned)(c - 'a' + 10);
        } else if (c >= 'A' && c <= 'F') {
            value |= (unsigned)(c - 'A' + 10);
        } else {
            return -1;
        }
    }
    *out = value;
    return 0;
}

static int tj_push_utf8(tj_buffer *buffer, unsigned code_point) {
    if (code_point < 0x80) {
        return tj_buffer_push(buffer, (char)code_point);
    }
    if (code_point < 0x800) {
        return tj_buffer_push(buffer, (char)(0xC0 | (code_point >> 6))) ||
               tj_buffer_push(buffer, (char)(0x80 | (code_point & 0x3F)));
    }
    if (code_point < 0x10000) {
        return tj_buffer_push(buffer, (char)(0xE0 | (code_point >> 12))) ||
               tj_buffer_push(buffer, (char)(0x80 | ((code_point >> 6) & 0x3F))) ||
               tj_buffer_push(buffer, (char)(0x80 | (code_point & 0x3F)));
    }
    return tj_buffer_push(buffer, (char)(0xF0 | (code_point >> 18))) ||
           tj_buffer_push(buffer, (char)(0x80 | ((code_point >> 12) & 0x3F))) ||
           tj_buffer_push(buffer, (char)(0x80 | ((code_point >> 6) & 0x3F))) ||
           tj_buffer_push(buffer, (char)(0x80 | (code_point & 0x3F)));
}

static int tj_parse_string(tj_parser *parser, char **out) {
    tj_buffer buffer = { NULL, 0, 0 };
    if (*parser->cursor != '"') {
        return tj_fail(parser, "expected a string");
    }
    parser->cursor++;
    if (tj_buffer_push(&buffer, '\0') != 0) {
        return tj_fail(parser, "out of memory");
    }
    buffer.length = 0;
    for (;;) {
        unsigned char c = (unsigned char)*parser->cursor;
        if (c == '\0' || c < 0x20) {
            free(buffer.bytes);
            return tj_fail(parser, "unterminated string");
        }
        parser->cursor++;
        if (c == '"') {
            break;
        }
        if (c != '\\') {
            if (tj_buffer_push(&buffer, (char)c) != 0) {
                free(buffer.bytes);
                return tj_fail(parser, "out of memory");
            }
            continue;
        }
        char escape = *parser->cursor++;
        char literal = 0;
        switch (escape) {
        case '"': literal = '"'; break;
        case '\\': literal = '\\'; break;
        case '/': literal = '/'; break;
        case 'b': literal = '\b'; break;
        case 'f': literal = '\f'; break;
        case 'n': literal = '\n'; break;
        case 'r': literal = '\r'; break;
        case 't': literal = '\t'; break;
        case 'u': {
            unsigned code_point;
            if (tj_hex4(parser->cursor, &code_point) != 0) {
                free(buffer.bytes);
                return tj_fail(parser, "bad \\u escape");
            }
            parser->cursor += 4;
            if (code_point >= 0xD800 && code_point <= 0xDBFF && parser->cursor[0] == '\\' &&
                parser->cursor[1] == 'u') {
                unsigned low;
                if (tj_hex4(parser->cursor + 2, &low) == 0 && low >= 0xDC00 && low <= 0xDFFF) {
                    code_point = 0x10000 + ((code_point - 0xD800) << 10) + (low - 0xDC00);
                    parser->cursor += 6;
                }
            }
            if (tj_push_utf8(&buffer, code_point) != 0) {
                free(buffer.bytes);
                return tj_fail(parser, "out of memory");
            }
            continue;
        }
        default:
            free(buffer.bytes);
            return tj_fail(parser, "bad escape");
        }
        if (tj_buffer_push(&buffer, literal) != 0) {
            free(buffer.bytes);
            return tj_fail(parser, "out of memory");
        }
    }
    *out = buffer.bytes;
    return 0;
}

static int tj_parse_value(tj_parser *parser, tj_value *out, int depth);

static int tj_append(tj_value *container, tj_value *item, char *key) {
    size_t count = container->count + 1;
    tj_value *items = realloc(container->items, count * sizeof(tj_value));
    if (items == NULL) {
        return -1;
    }
    container->items = items;
    if (container->type == TJ_OBJECT) {
        char **keys = realloc(container->keys, count * sizeof(char *));
        if (keys == NULL) {
            return -1;
        }
        container->keys = keys;
        container->keys[container->count] = key;
    }
    container->items[container->count] = *item;
    container->count = count;
    return 0;
}

static int tj_parse_container(tj_parser *parser, tj_value *out, int depth, char close) {
    int is_object = close == '}';
    out->type = is_object ? TJ_OBJECT : TJ_ARRAY;
    parser->cursor++;
    tj_skip_space(parser);
    if (*parser->cursor == close) {
        parser->cursor++;
        return 0;
    }
    for (;;) {
        char *key = NULL;
        tj_value item;
        memset(&item, 0, sizeof item);
        tj_skip_space(parser);
        if (is_object) {
            if (tj_parse_string(parser, &key) != 0) {
                return -1;
            }
            tj_skip_space(parser);
            if (*parser->cursor != ':') {
                free(key);
                return tj_fail(parser, "expected ':'");
            }
            parser->cursor++;
        }
        if (tj_parse_value(parser, &item, depth + 1) != 0) {
            free(key);
            tj_free(&item);
            return -1;
        }
        if (tj_append(out, &item, key) != 0) {
            free(key);
            tj_free(&item);
            return tj_fail(parser, "out of memory");
        }
        tj_skip_space(parser);
        if (*parser->cursor == ',') {
            parser->cursor++;
            continue;
        }
        if (*parser->cursor == close) {
            parser->cursor++;
            return 0;
        }
        return tj_fail(parser, is_object ? "expected ',' or '}'" : "expected ',' or ']'");
    }
}

static int tj_parse_value(tj_parser *parser, tj_value *out, int depth) {
    memset(out, 0, sizeof *out);
    if (depth > TJ_MAX_DEPTH) {
        return tj_fail(parser, "nested too deeply");
    }
    tj_skip_space(parser);
    char c = *parser->cursor;
    if (c == '{') {
        return tj_parse_container(parser, out, depth, '}');
    }
    if (c == '[') {
        return tj_parse_container(parser, out, depth, ']');
    }
    if (c == '"') {
        out->type = TJ_STRING;
        return tj_parse_string(parser, &out->string);
    }
    if (strncmp(parser->cursor, "true", 4) == 0) {
        out->type = TJ_BOOL;
        out->boolean = 1;
        parser->cursor += 4;
        return 0;
    }
    if (strncmp(parser->cursor, "false", 5) == 0) {
        out->type = TJ_BOOL;
        parser->cursor += 5;
        return 0;
    }
    if (strncmp(parser->cursor, "null", 4) == 0) {
        out->type = TJ_NULL;
        parser->cursor += 4;
        return 0;
    }
    if (c == '-' || (c >= '0' && c <= '9')) {
        char *end = NULL;
        out->type = TJ_NUMBER;
        out->number = strtod(parser->cursor, &end);
        if (end == parser->cursor) {
            return tj_fail(parser, "bad number");
        }
        parser->cursor = end;
        return 0;
    }
    return tj_fail(parser, "unexpected character");
}

int tj_parse(const char *text, tj_value *out, char *error, size_t error_size) {
    tj_parser parser = { text, NULL };
    memset(out, 0, sizeof *out);
    if (text == NULL) {
        parser.failure = "no document";
    } else if (tj_parse_value(&parser, out, 0) == 0) {
        tj_skip_space(&parser);
        if (*parser.cursor == '\0') {
            return 0;
        }
        parser.failure = "trailing characters";
    }
    tj_free(out);
    if (error != NULL && error_size > 0) {
        snprintf(error, error_size, "invalid JSON: %s", parser.failure ? parser.failure : "unknown");
    }
    return -1;
}

void tj_free(tj_value *value) {
    if (value == NULL) {
        return;
    }
    for (size_t i = 0; i < value->count; i++) {
        tj_free(&value->items[i]);
        if (value->keys != NULL) {
            free(value->keys[i]);
        }
    }
    free(value->items);
    free(value->keys);
    free(value->string);
    memset(value, 0, sizeof *value);
}

const tj_value *tj_get(const tj_value *object, const char *key) {
    if (object == NULL || object->type != TJ_OBJECT) {
        return NULL;
    }
    for (size_t i = 0; i < object->count; i++) {
        if (strcmp(object->keys[i], key) == 0) {
            return &object->items[i];
        }
    }
    return NULL;
}

const char *tj_string(const tj_value *value) {
    return value != NULL && value->type == TJ_STRING ? value->string : NULL;
}

int tj_number(const tj_value *value, double *out) {
    if (value == NULL) {
        return -1;
    }
    if (value->type == TJ_NUMBER) {
        *out = value->number;
        return 0;
    }
    if (value->type == TJ_STRING && value->string[0] != '\0') {
        char *end = NULL;
        double number = strtod(value->string, &end);
        if (end != value->string && *end == '\0') {
            *out = number;
            return 0;
        }
    }
    return -1;
}
