// SPDX-FileCopyrightText: Steven Ward
// SPDX-License-Identifier: MPL-2.0

/// Thread-safe C++ circular buffer
/**
* \file
* \author Steven Ward
*
* \sa https://codetrips.com/2020/07/26/modern-c-writing-a-thread-safe-queue/
*/

#pragma once

#include "unary_predicate_wrapper.hpp"

#include <array>
#include <concepts>
#include <cstddef>
#include <functional>
#include <mutex>
#include <optional>
#include <shared_mutex>
#include <utility>
#include <vector>

enum class PUSH_RESULT
{
    NOT_PUSHED,
    PUSHED_BUT_SIZE_UNCHANGED,
    PUSHED_AND_SIZE_INCREASED,
};

/// Snapshot of a circqueue's state, which might be stale before the caller uses it
struct circqueue_stale_info
{
    size_t head;
    size_t tail;
    size_t size;
    bool empty;
    bool full;
};

/// Thread-safe circular queue that uses a std::shared_mutex
/**
* \note \c for_each, \c all_of, \c any_of, and \c none_of call their function argument
* while holding a shared lock.  That function must not call a member of the same queue
* other than \c max_size.  A call to \c push, \c pop, or \c reset deadlocks.
*/
template <typename T, size_t N>
requires std::default_initializable<T> && std::movable<T> && (N >= 1)
class circqueue
{
private:
    size_t head = 0; // remove from the front (head)
    size_t tail = 0; // add to the back (tail)
    size_t size = 0; // the number of elements in the circular queue
    mutable std::shared_mutex mtx;
    std::array<T, N> buf;

    // intentionally private and not thread-safe
    constexpr bool is_empty() const { return size == 0; }

    // intentionally private and not thread-safe
    constexpr bool is_full() const { return size == N; }

    // intentionally private and not thread-safe
    constexpr bool next(size_t& i) const
    {
        if (++i == N)
            i = 0; // index rollover
        return i != tail;
    }

    // shared by both push overloads
    // Forward x only after the full check, so a refused push does not move from it.
    template <typename U>
    PUSH_RESULT push_impl(U&& x, const bool overwrite_if_full)
    {
        std::unique_lock lock{mtx};

        PUSH_RESULT ret = PUSH_RESULT::NOT_PUSHED;

        if (is_full() && !overwrite_if_full)
            return ret;

        buf[tail] = std::forward<U>(x); // add to tail

        if (is_full())
        {
            if (++head == N) // inc head
                head = 0;    // head rollover

            ret = PUSH_RESULT::PUSHED_BUT_SIZE_UNCHANGED;
        }
        else
        {
            ++size;

            ret = PUSH_RESULT::PUSHED_AND_SIZE_INCREASED;
        }

        if (++tail == N) // inc tail
            tail = 0;    // tail rollover

        return ret;
    }

public:
    using value_type = T;

    /// the maximum possible number of elements in the circular queue
    constexpr auto max_size() const { return N; }

    /// get information (which might be stale before the caller uses it) about the circular
    /// queue
    /*
    * https://codetrips.com/2020/07/26/modern-c-writing-a-thread-safe-queue/
    * """
    * A more subtle API change is the removal of the empty() method from public
    * access: now clients can no longer query the Queue about its state, but
    * can only infer its “emptiness state” by attempting to pop an element and
    * obtaining an empty optional.
    *
    * The reason for this is that under no circumstances the Queue can
    * guarantee that matters won’t change between the time the client queries
    * empty() and the time pop() is called, making the point entirely moot, and
    * this code a potential source of intermittent (read: hard to pin) bugs:
    *
    *   if (!queue.empty()) {
    *     // What could possibly go wrong? A lot, it turns out.
    *     auto elem = *queue.pop();
    *   }
    *
    * Obviously, there is a perfectly legitimate use case for the use of
    * empty() as a simple “informational” (and, necessarily, ephemeral)
    * assessment of the state of the Queue, but personally I just prefer to
    * take the gun away from the child, as it would require (a) adding in
    * large, bold font a warning to the user and (b) relying on the user to
    * actually heed that warning.
    *
    * This is a more general approach to API design that holds, loosely: “Make
    * interfaces easy to use right, and hard to use wrong” (originally
    * attributed to Martin Fowler).
    * """
    */
    [[nodiscard]] circqueue_stale_info get_stale_info() const
    {
        std::shared_lock lock{mtx};

        return {head, tail, size, is_empty(), is_full()};
    }

    /// add \a x to the back
    /**
    * \retval PUSH_RESULT::NOT_PUSHED if \a x was not pushed
    * \retval PUSH_RESULT::PUSHED_BUT_SIZE_UNCHANGED if \a x was pushed but the size did not
    * change because the queue was full
    * \retval PUSH_RESULT::PUSHED_AND_SIZE_INCREASED if \a x was pushed and the size increased
    *
    * An rvalue \a x is moved from only if it is pushed.  After \c PUSH_RESULT::NOT_PUSHED,
    * the caller still owns it.
    */
    [[nodiscard]] PUSH_RESULT push(const T& x, const bool overwrite_if_full = false)
    {
        return push_impl(x, overwrite_if_full);
    }

    /// \copydoc push(const T&, bool)
    [[nodiscard]] PUSH_RESULT push(T&& x, const bool overwrite_if_full = false)
    {
        return push_impl(std::move(x), overwrite_if_full);
    }

    /// remove the value from the front
    [[nodiscard]] std::optional<T> pop()
    {
        std::unique_lock lock{mtx};

        if (is_empty())
            return std::nullopt;

        std::optional<T> ret{std::move(buf[head])}; // get from head
        buf[head] = T{};                            // reset element

        --size;

        if (++head == N) // inc head
            head = 0;    // head rollover

        return ret;
    }

    /// get the value at the front
    std::optional<T> front() const
    requires std::copy_constructible<T>
    {
        std::shared_lock lock{mtx};

        if (is_empty())
            return std::nullopt;

        return buf[head];
    }

    /// get the value at the back
    std::optional<T> back() const
    requires std::copy_constructible<T>
    {
        std::shared_lock lock{mtx};

        if (is_empty())
            return std::nullopt;

        return buf[tail == 0 ? N - 1 : tail - 1];
    }

    void reset()
    {
        std::unique_lock lock{mtx};

        // fill would copy T{} into each slot, which a move-only T cannot do.
        for (auto& x : buf)
            x = T{};
        tail = 0;
        head = 0;
        size = 0;
    }

    void for_each(const std::function<void(const T&)>& f) const
    {
        std::shared_lock lock{mtx};

        if (is_empty())
            return;

        size_t i = head;

        do
        {
            f(buf[i]);
        }
        while (next(i));
    }

    // https://en.cppreference.com/w/cpp/algorithm/all_any_none_of

    /// check if unary predicate \a f returns \c true for all elements
    bool all_of(const unary_predicate_wrapper<const T&>& f) const
    {
        std::shared_lock lock{mtx};

        if (is_empty())
            return true;

        size_t i = head;

        do
        {
            if (!f(buf[i]))
                return false;
        }
        while (next(i));

        return true;
    }

    /// check if unary predicate \a f returns \c true for at least one element
    bool any_of(const unary_predicate_wrapper<const T&>& f) const
    {
        std::shared_lock lock{mtx};

        if (is_empty())
            return false;

        size_t i = head;

        do
        {
            if (f(buf[i]))
                return true;
        }
        while (next(i));

        return false;
    }

    /// check if unary predicate \a f returns \c true for no elements
    bool none_of(const unary_predicate_wrapper<const T&>& f) const
    {
        std::shared_lock lock{mtx};

        if (is_empty())
            return true;

        size_t i = head;

        do
        {
            if (f(buf[i]))
                return false;
        }
        while (next(i));

        return true;
    }

    /// get a copy of the circular queue as a \c std::vector
    std::vector<T> as_vector() const
    requires std::copy_constructible<T>
    {
        std::shared_lock lock{mtx};

        if (is_empty())
            return {};

        std::vector<T> ret;
        ret.reserve(size);

        size_t i = head;

        do
        {
            ret.push_back(buf[i]);
        }
        while (next(i));

        return ret;
    }
};
