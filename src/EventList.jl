#  _____                 _   _                             _ _   |  Events and processes
# | ____|_   _____ _ __ | |_| |    ___   ___  _ __ ___    (_) |  |  woven together
# |  _| \ \ / / _ \ '_ \| __| |   / _ \ / _ \| '_ ` _ \   | | |  |
# | |___ \ V /  __/ | | | |_| |__| (_) | (_) | | | | | |_ | | |  |  M. Douglas Williams
# |_____| \_/ \___|_| |_|\__|_____\___/ \___/|_| |_| |_(_)/ |_|  |  and other contributors
#                                                       |__/     |
#
# A discrete-event and continuous simulation engine and language in Julia.
#
# Licensed under the MIT License. See LICENSE.md file in the project root for full license
# information.


# The future event list is a binary min-heap. Each entry keeps the time and
# insertion number its notice had when it was added, so the heap's order never
# changes under it, and ties run first in, first out, as in a sorted list.

"""
    HeapEntry

An entry in an [`EventHeap`](@ref): a notice, with the `time` and `seq` it had
when it was added.
"""
struct HeapEntry
    time::Float64
    seq::UInt64
    notice::Notice
end

Base.isless(a::HeapEntry, b::HeapEntry) =
    a.time < b.time || (a.time == b.time && a.seq < b.seq)

"""
    _live(entry::HeapEntry)

Return `true` unless the entry is stale: a process notice that has since been
taken off the future event list by [`interrupt`](@ref), or put back on it with
a new insertion number, or the timer of a request that is no longer waiting.
Stale entries stay in the heap, so taking a process off the list costs nothing.
They are skipped when they reach the top, or removed by `_sweep!` before
then. A stale entry never becomes live again.
"""
function _live(entry::HeapEntry)
    element = entry.notice.element
    element isa Event && return true        # the most common, so checked first
    element isa Process && return entry.notice.seq == entry.seq
    element isa RequestTimer && return _is_live(element)
    element isa SelectTimer && return _is_live(element)
    element isa SendTimer && return _is_live(element)
    return true
end

"""
    EventHeap

The future event list: a binary min-heap of notices, earliest first, ties in
the order they were scheduled. Adding a notice and taking the next one both
take time proportional to the logarithm of the list's length, on average.

Stale entries (see `_live`) are removed when the heap reaches `sweep_at`
entries, so they can't pile up, each keeping a process in memory, when they
are due long after the rest.
"""
mutable struct EventHeap
    const entries::Vector{HeapEntry}
    sweep_at::Int
end

const MIN_SWEEP = 1024      # a heap shorter than this isn't worth sweeping

EventHeap() = EventHeap(HeapEntry[], MIN_SWEEP)

"""
    _sweep!(heap::EventHeap)

Remove the stale entries, and do so again when the heap is twice as long as it
is then. A sweep takes time proportional to the heap's length, so spread over
the notices added since the last one, it costs each a constant time.
"""
function _sweep!(heap::EventHeap)
    entries = heap.entries
    before = length(entries)
    filter!(_live, entries)
    if length(entries) < before         # put what is left back in heap order
        for i in length(entries) ÷ 2:-1:1
            _sift_down!(entries, i)
        end
    end
    heap.sweep_at = max(MIN_SWEEP, 2 * length(entries))
    return nothing
end

"Add `notice` to the heap, with its current time and insertion number."
function Base.push!(heap::EventHeap, notice::Notice)
    entries = heap.entries
    length(entries) >= heap.sweep_at && _sweep!(heap)
    push!(entries, HeapEntry(notice.time, notice.seq, notice))
    _sift_up!(entries, length(entries))
    return heap
end

"""
    _pop_live!(heap::EventHeap)

Remove and return the earliest notice that isn't stale, or `nothing` if there
is none.
"""
function _pop_live!(heap::EventHeap)
    entries = heap.entries
    while !isempty(entries)
        entry = _pop_min!(entries)
        _live(entry) && return entry.notice
    end
    return nothing
end

"""
    _next_time(heap::EventHeap)

Return the time of the earliest notice that isn't stale, or `Inf` if there is
none. Stale entries ahead of it are removed.
"""
function _next_time(heap::EventHeap)
    entries = heap.entries
    while !isempty(entries)
        entry = entries[1]
        _live(entry) && return entry.time
        _pop_min!(entries)
    end
    return Inf
end

"""
    notices(heap::EventHeap)

Return the notices in the heap that aren't stale, earliest first. Takes time
proportional to the heap's length; for inspecting the list, not for running
it.
"""
notices(heap::EventHeap) =
    [entry.notice for entry in sort(filter(_live, heap.entries))]

function _sift_up!(entries::Vector{HeapEntry}, i::Int)
    entry = entries[i]
    while i > 1
        parent = i >> 1
        entry < entries[parent] || break
        entries[i] = entries[parent]
        i = parent
    end
    entries[i] = entry
    return nothing
end

function _sift_down!(entries::Vector{HeapEntry}, i::Int)
    n = length(entries)
    entry = entries[i]
    while (child = 2i) <= n
        if child < n && entries[child + 1] < entries[child]
            child += 1
        end
        entries[child] < entry || break
        entries[i] = entries[child]
        i = child
    end
    entries[i] = entry
    return nothing
end

function _pop_min!(entries::Vector{HeapEntry})
    top = entries[1]
    last = pop!(entries)
    if !isempty(entries)
        entries[1] = last
        _sift_down!(entries, 1)
    end
    return top
end
