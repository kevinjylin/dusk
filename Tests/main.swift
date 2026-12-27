import AppKit

// Exercise colour state without changing any connected display.
let baseline: Display.ColourTable.Channels = ([0, 0.8], [0, 0.6], [0, 0.4])
let warm = RGB(r: 1, g: 0.5, b: 0.25)
var first = Display.ColourTable(baseline: baseline)
var second = Display.ColourTable(baseline: baseline)
var attempts = 0
func write(_ table: Display.ColourTable.Channels) -> CGError {
    attempts += 1
    if attempts <= 2 {
        precondition(table.r == baseline.r && table.g == [0, 0.3] && table.b == [0, 0.1])
    } else {
        precondition(table.r == baseline.r && table.g == baseline.g && table.b == baseline.b)
    }
    return attempts.isMultiple(of: 2) ? .success : .failure
}
precondition(!first.apply(warm, write: write))
precondition(first.tint == nil && first.baseline != nil)
precondition(second.apply(warm) { _ in .success })
precondition(first.apply(warm, write: write))
precondition(first.tint == warm && attempts == 2)
precondition(second.apply(warm) { _ in fatalError("Redundant second display write") })
precondition(!first.apply(nil, write: write))
precondition(first.tint == warm && first.baseline != nil)
precondition(first.apply(nil, write: write))
precondition(first.tint == nil && first.baseline == nil && attempts == 4)
precondition(first.apply(nil) { _ in fatalError("Redundant restore") })
precondition(second.tint == warm && second.baseline != nil)
print("Passed tint failure, restore failure, calibration and display isolation checks")
