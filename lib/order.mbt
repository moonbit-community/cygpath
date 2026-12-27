// Ordering follows newlib's Bentley–McIlroy partition scheme. Its choice of
// pivot and placement of equal keys are observable for MSYS2's partial order.
// Copyright (c) 1992, 1993 The Regents of the University of California.
// See third_party/newlib/LICENSE.txt.

///|
fn runtime_order(
  indices : Array[Int32],
  compare : (Int32, Int32) -> Int32,
) -> Unit {
  fn compare_at(a : Int32, b : Int32) -> Int32 {
    compare(indices[a], indices[b])
  }
  fn exchange(i : Int32, j : Int32) -> Unit {
    let saved = indices[i]
    indices[i] = indices[j]
    indices[j] = saved
  }
  fn insertion(start : Int32, end : Int32) -> Unit {
    for i in (start + 1)..<end {
      let mut j = i
      while j > start && compare_at(j - 1, j) > 0 {
        exchange(j, j - 1)
        j -= 1
      }
    }
  }
  fn median(x : Int32, y : Int32, z : Int32) -> Int32 {
    let ascending = compare_at(x, y) < 0
    let yz = compare_at(y, z)
    if (ascending && yz < 0) || (!ascending && yz > 0) {
      return y
    }
    if (compare_at(x, z) < 0) == ascending {
      z
    } else {
      x
    }
  }
  fn pivot(a : Int32, b : Int32) -> Int32 {
    let size = b - a
    let m = a + size / 2
    if size == 7 {
      return m
    }
    if size <= 40 {
      return median(a, m, b - 1)
    }
    let step = size / 8
    median(
      median(a, a + step, a + 2 * step),
      median(m - step, m, m + step),
      median(b - 1 - 2 * step, b - 1 - step, b - 1),
    )
  }
  let pending = [(0, indices.length())]
  while pending.pop() is Some((start, end)) {
    if end - start < 7 {
      insertion(start, end)
      continue
    }
    exchange(start, pivot(start, end))
    let key = indices[start]
    let mut left = start + 1
    let mut right = end - 1
    let mut front = left
    let mut back = right
    let mut moved = false
    while left <= right {
      let a = compare(indices[left], key)
      if a <= 0 {
        if a == 0 {
          exchange(front, left)
          front += 1
          moved = true
        }
        left += 1
        continue
      }
      let b = compare(indices[right], key)
      if b >= 0 {
        if b == 0 {
          exchange(right, back)
          back -= 1
          moved = true
        }
        right -= 1
        continue
      }
      exchange(left, right)
      left += 1
      right -= 1
      moved = true
    }
    if !moved {
      insertion(start, end)
      continue
    }
    let less = left - front
    let more = back - right
    let first = less.min(front - start)
    let last = more.min(end - 1 - back)
    for i in 0..<first {
      exchange(start + i, left - first + i)
    }
    for i in 0..<last {
      exchange(left + i, end - last + i)
    }
    if less > 1 {
      pending.push((start, start + less))
    }
    if more > 1 {
      pending.push((end - more, end))
    }
  }
}
