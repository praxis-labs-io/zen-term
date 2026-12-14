/// Why a script run in a page gave no value.
public enum PageScriptError: Error, Equatable {
    /// The script threw, with the exception's message.
    case threw(String)
    /// The script's value has no JSON form, with the reason.
    case unencodable(String)
    /// The script had not finished at the deadline, in seconds.
    case timedOut(Double)
    /// A load replaced the page's document before the script finished.
    case replaced
}
