extension Interface {
  /// Whether `keystow` with no command opens the interface in `context` (decision 0008: "When it opens"): standard
  /// input and standard output are both terminals, and `TERM` names one that has an alternate screen. Anywhere else it
  /// prints its usage.
  static func opens(in context: Context) -> Bool {
    context.input.isTerminal && context.outputIsTerminal && context.hasAlternateScreen
  }
}
