/// Why a read of a page's content gave no answer.
public enum PageReadError: Error, Equatable {
    /// The page had not answered at the deadline, in seconds.
    case timedOut(Double)
    /// A load replaced the page's document before it answered.
    case replaced
}
