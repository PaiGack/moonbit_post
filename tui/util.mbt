// Derived from PaiGack/moonbit_dive tui/util.mbt
// https://github.com/PaiGack/moonbit_dive/blob/main/tui/util.mbt
// Apache-2.0 (见仓库根 LICENSE / NOTICE)

///|
/// 夹在 `[low, high]` 内；`high < low` 时返回 `low`。
pub fn clamp(value : Int32, low : Int32, high : Int32) -> Int32 {
  if high < low {
    return low
  }
  if value < low {
    low
  } else if value > high {
    high
  } else {
    value
  }
}

///|
/// 取大者。
pub fn max(a : Int32, b : Int32) -> Int32 {
  if a > b {
    a
  } else {
    b
  }
}

///|
/// 取小者。
pub fn min(a : Int32, b : Int32) -> Int32 {
  if a < b {
    a
  } else {
    b
  }
}

///|
