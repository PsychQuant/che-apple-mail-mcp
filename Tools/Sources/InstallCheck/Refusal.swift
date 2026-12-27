/// Why the instructions do not pass. There is no third way: what the check cannot decide is never a pass.
public enum Refusal: Error, Equatable {
    /// The README or a marketplace is wrong.
    case invalid(String)
    /// It could not be found out, such as after a network failure.
    case uncertain(String)

    static let redirected = Refusal.invalid("redirected plugin commands are unsupported")
}
