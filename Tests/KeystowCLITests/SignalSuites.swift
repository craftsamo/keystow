import Testing

/// The parent of every suite whose tests install process-wide signal handlers: the prompt, the terminal session and the
/// terminal events. A handler that is installed over another's, and put back after it, would leave one that points
/// nowhere, so these suites run one at a time. Suites nested in it inherit `.serialized`.
@Suite(.serialized) enum SignalSuites {}
