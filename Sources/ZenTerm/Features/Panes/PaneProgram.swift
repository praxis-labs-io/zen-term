struct PaneProgram: Equatable {
    let command: String
    var exitClosesPane = false
    var marksExit = false
    // Who started it, given to the pane before its program runs, so its terminal carries the labels from the start.
    var record = PaneRecord()
}
