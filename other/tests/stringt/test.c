// SPDX-FileCopyrightText: Steven Ward
// SPDX-License-Identifier: MPL-2.0

/// Tests of the truncating strtcpy and strtcat in stringt.h
/**
* \file
* This file is built as both C and C++, so keep it valid in both.
*
* stringt.h is found through the -iquote directory in CPPFLAGS.
*/

// Every test is an assert, so the tests must keep checking in a build that defines NDEBUG.
#undef NDEBUG
#include <assert.h>
#include <string.h>

#include "stringt.h"

static void
test_strtcpy()
{
    constexpr size_t size = 10;
    char buf[size] = {};
    char* const buf_last = &buf[size - 1];
    char* dst = nullptr;
    const char* trunc_at = nullptr;

    // A string that does not fit is truncated, and trunc_at points at its first character
    // not copied.
    const char* const world = " world";
    dst = strtcpy(buf, buf_last, "Hello", &trunc_at);
    assert(dst == &buf[5]);
    assert(trunc_at == nullptr);
    dst = strtcpy(dst, buf_last, world, &trunc_at);
    assert(dst == buf_last);
    assert(trunc_at == &world[4]);
    assert(strcmp(buf, "Hello wor") == 0);

    // A string that exactly fills buf also returns buf_last, so only trunc_at tells it apart
    // from truncation.  Here, trunc_at stays nullptr.
    trunc_at = nullptr;
    dst = strtcpy(buf, buf_last, "Hello", &trunc_at);
    dst = strtcpy(dst, buf_last, " foo", &trunc_at);
    dst = strtcpy(dst, buf_last, "", &trunc_at);
    assert(dst == buf_last);
    assert(trunc_at == nullptr);
    assert(strcmp(buf, "Hello foo") == 0);

    // After truncation, later copies in the chain copy nothing and leave trunc_at at the
    // first truncation.
    trunc_at = nullptr;
    const char* const baar = " baar";
    const char* const more = "more";
    dst = strtcpy(buf, buf_last, "Hello", &trunc_at);
    dst = strtcpy(dst, buf_last, baar, &trunc_at);
    dst = strtcpy(dst, buf_last, "", &trunc_at);
    assert(dst == buf_last);
    assert(trunc_at == &baar[4]);
    dst = strtcpy(dst, buf_last, more, &trunc_at);
    assert(dst == buf_last);
    assert(trunc_at == &baar[4]);
    assert(strcmp(buf, "Hello baa") == 0);

    // A trunc_at that already records a truncation is not overwritten by a new one.
    const char* const earlier = "earlier";
    trunc_at = earlier;
    dst = strtcpy(buf, buf_last, "Hello world", &trunc_at);
    assert(dst == buf_last);
    assert(trunc_at == earlier);
    assert(strcmp(buf, "Hello wor") == 0);

    // trunc_at may be nullptr.
    dst = strtcpy(buf, buf_last, "Hello world", nullptr);
    assert(dst == buf_last);
    assert(strcmp(buf, "Hello wor") == 0);

    // Strings that fit with room to spare return the new NUL character, not buf_last.
    trunc_at = nullptr;
    dst = strtcpy(buf, buf_last, "H", &trunc_at);
    dst = strtcpy(dst, buf_last, "W", &trunc_at);
    assert(dst == &buf[2]);
    assert(trunc_at == nullptr);
    assert(strcmp(buf, "HW") == 0);
}

static void
test_strtcat()
{
    constexpr size_t size = 10;
    char buf[size] = "Hello";
    char* const buf_last = &buf[size - 1];
    char* dst = nullptr;
    const char* trunc_at = nullptr;

    // A string that exactly fills buf is not truncation.
    dst = strtcat(buf, buf_last, " foo", &trunc_at);
    assert(dst == buf_last);
    assert(trunc_at == nullptr);
    assert(strcmp(buf, "Hello foo") == 0);

    // With buf already full, nothing is copied, and trunc_at points at the start of the string.
    const char* const bar = "bar";
    dst = strtcat(buf, buf_last, bar, &trunc_at);
    assert(dst == buf_last);
    assert(trunc_at == bar);
    assert(strcmp(buf, "Hello foo") == 0);

    // With no NUL character at or before buf_last, nothing is copied, *buf_last becomes NUL,
    // and nothing past buf_last is written.
    char big[8] = "abcdefg";
    const char* const xy = "XY";
    trunc_at = nullptr;
    dst = strtcat(big, &big[3], xy, &trunc_at);
    assert(dst == &big[3]);
    assert(trunc_at == xy);
    assert(memcmp(big, "abc\0efg", sizeof(big)) == 0);

    // The same case leaves a trunc_at that already records a truncation unchanged.
    char big2[8] = "abcdefg";
    const char* const earlier = "earlier";
    trunc_at = earlier;
    dst = strtcat(big2, &big2[3], xy, &trunc_at);
    assert(dst == &big2[3]);
    assert(trunc_at == earlier);
    assert(memcmp(big2, "abc\0efg", sizeof(big2)) == 0);

    // In the same case, trunc_at may be nullptr.
    char big3[8] = "abcdefg";
    dst = strtcat(big3, &big3[3], xy, nullptr);
    assert(dst == &big3[3]);
    assert(memcmp(big3, "abc\0efg", sizeof(big3)) == 0);

    // A NUL character just past buf_last is not found.
    char past[8] = "abcd";
    trunc_at = nullptr;
    dst = strtcat(past, &past[3], xy, &trunc_at);
    assert(dst == &past[3]);
    assert(trunc_at == xy);
    assert(strcmp(past, "abc") == 0);

    // A NUL character at buf_last is found, so appending an empty string is not truncation.
    char full[4] = "abc";
    trunc_at = nullptr;
    dst = strtcat(full, &full[3], "", &trunc_at);
    assert(dst == &full[3]);
    assert(trunc_at == nullptr);
    assert(strcmp(full, "abc") == 0);

    // A result that does not fill the buffer returns the new NUL character, not buf_last.
    char part[size] = "Hello";
    trunc_at = nullptr;
    dst = strtcat(part, &part[size - 1], "ab", &trunc_at);
    assert(dst == &part[7]);
    assert(trunc_at == nullptr);
    assert(strcmp(part, "Helloab") == 0);
}

int main()
{
    test_strtcpy();
    test_strtcat();
    return 0;
}
