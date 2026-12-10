// The part of the prototype that needs the owner of the Mac: what a Touch ID prompt does for keys of the Secure
// Enclave. Each step says what to do, and a step that was done another way is asked for again, so that a touch out
// of habit does not stand for a press of Cancel. What a step finds is said, and kept in the file of results.
import CoreGraphics
import Foundation
import LocalAuthentication

/// How long a step waits for nobody to answer, in seconds, before it takes the dialog down.
private let unansweredLimit = 8.0

nonisolated(unsafe) private var resultsFile: FileHandle?

/// Says what a step found, and keeps it.
private func record(_ text: String) {
  say("    | \(text)")
  resultsFile?.write(Data((text + "\n").utf8))
}

/// Asks the person at the Mac, and keeps the line they type under `label`.
private func ask(_ question: String, as label: String) -> String {
  FileHandle.standardOutput.write(Data((question + " ").utf8))
  let answer = (readLine() ?? "").trimmingCharacters(in: .whitespaces)
  resultsFile?.write(Data("\(label): \(answer.isEmpty ? "(left empty)" : answer)\n".utf8))
  return answer
}

private func waitForReturn(_ text: String = "Press Return when you have read this.") {
  FileHandle.standardOutput.write(Data((text + " ").utf8))
  _ = readLine()
}

/// How an error reads in the results: its domain and code, which do not depend on the language of the Mac.
private func describe(_ error: any Error) -> String {
  let bridged = error as NSError
  return "\(bridged.domain) \(bridged.code)"
}

/// How long ago `start` was, in whole seconds.
private func seconds(since start: UInt64) -> String { String(format: "%.0f s", milliseconds(since: start) / 1000) }

/// One try at opening a value with the Mac's keys under a context.
private struct Attempt {
  var opened = false
  var failure = ""
  /// How long restoring the keys and each of their operations took, in milliseconds.
  var restoring = 0.0
  var timing = MacStanza.Timing()

  var summary: String {
    opened
      ? "opened: the keys restored in \(format(restoring)), ML-KEM in \(format(timing.lattice)), "
        + "P-256 in \(format(timing.curve))"
      : "NOT opened: \(failure)"
  }
}

private func attempt(_ number: Int, _ files: Files, _ context: LAContext) -> Attempt {
  var result = Attempt()
  let started = DispatchTime.now().uptimeNanoseconds
  do {
    let sealed = try String(contentsOf: files.value(number), encoding: .utf8)
    let start = DispatchTime.now().uptimeNanoseconds
    let keys = try MacKeys(files, under: context)
    result.restoring = milliseconds(since: start)
    let value = try SealedValue.open(sealed) { stanzas in
      try MacStanza.unwrap(
        SealedValue.stanza(MacStanza.type, among: stanzas), curve: keys.curve, lattice: keys.lattice,
        timing: &result.timing)
    }
    guard value == Probe.values[number - 1] else { throw FormatError(description: "not the value that was sealed") }
    result.opened = true
  } catch let failure as MacStanza.Failure {
    result.failure =
      "\(failure.step) failed after \(format(milliseconds(since: started))) with "
      + describe(failure.underlying)
  } catch let failure as FormatError {
    result.failure = failure.description
  } catch {
    result.failure = "restoring the keys failed after \(format(milliseconds(since: started))) with \(describe(error))"
  }
  return result
}

/// Runs `attempt` on a thread of its own and gives up on it after `limit` seconds, by invalidating its context.
private func attemptGivingUp(after limit: Double, _ number: Int, _ files: Files, _ context: LAContext) -> Attempt {
  let done = DispatchSemaphore(value: 0)
  nonisolated(unsafe) var result = Attempt()
  Thread.detachNewThread {
    result = attempt(number, files, context)
    done.signal()
  }
  if done.wait(timeout: .now() + limit) == .timedOut {
    context.invalidate()
    if done.wait(timeout: .now() + 20) == .timedOut {
      say("The operation outlived its context. If a dialog is up, press its Cancel button.")
      done.wait()
      result.opened = false
      result.failure = "went on for more than 20 s after its context was invalidated"
    }
  }
  return result
}

/// What asking ahead of the operation gave: an approval, or the error.
private struct Asked {
  var failure: String?
  var time = 0.0

  var approved: Bool { failure == nil }
  var summary: String {
    failure.map { "NOT approved after \(format(time)): \($0)" } ?? "approved after \(format(time))"
  }
}

/// Asks for the right to exchange keys, as keystow would before it opens a value, with `reason` in the dialog. With
/// a limit it gives up after that many seconds, by invalidating the context.
private func askAhead(_ context: LAContext, reason: String, givingUpAfter limit: Double? = nil) throws -> Asked {
  let control = try MacKeys.accessControl()
  let done = DispatchSemaphore(value: 0)
  nonisolated(unsafe) var failure: String?
  let start = DispatchTime.now().uptimeNanoseconds
  context.evaluateAccessControl(control, operation: .useKeyKeyExchange, localizedReason: reason) { success, error in
    if !success { failure = error.map(describe) ?? "no error was given" }
    done.signal()
  }
  guard let limit else {
    done.wait()
    return Asked(failure: failure, time: milliseconds(since: start))
  }
  if done.wait(timeout: .now() + limit) == .timedOut {
    context.invalidate()
    if done.wait(timeout: .now() + 20) == .timedOut {
      say("The dialog outlived its context. If it is still up, press its Cancel button.")
      done.wait()
      failure = "went on for more than 20 s after its context was invalidated"
    }
  }
  return Asked(failure: failure, time: milliseconds(since: start))
}

private func screenIsLocked() -> Bool {
  guard let session = CGSessionCopyCurrentDictionary() as? [String: Any] else { return false }
  return session["CGSSessionScreenIsLocked"] as? Bool ?? false
}

/// Three sounds, for a person who cannot see the terminal behind a locked screen.
private func playEndSound() {
  for _ in 0..<3 {
    let player = Process()
    player.executableURL = URL(fileURLWithPath: "/usr/bin/afplay")
    player.arguments = ["/System/Library/Sounds/Glass.aiff"]
    guard (try? player.run()) != nil else { return }
    player.waitUntilExit()
  }
}

/// Asks ahead until the person does what the step is for, three times at most. `wanted` is whether the step is for
/// an approval, and `again` what to say when it went the other way.
private func askAheadUntil(
  approved wanted: Bool, again: String, reason: String, givingUpAfter limit: Double? = nil,
  context: () -> LAContext
) throws -> Asked {
  var asked = Asked()
  for round in 1...3 {
    waitForReturn()
    asked = try askAhead(context(), reason: reason, givingUpAfter: limit)
    record("try \(round): \(asked.summary)")
    if asked.approved == wanted { break }
    say(again + (round < 3 ? " Once more, please." : ""))
  }
  return asked
}

func guided(_ files: Files, resultsPath: String) throws {
  FileManager.default.createFile(atPath: resultsPath, contents: nil)
  resultsFile = FileHandle(forWritingAtPath: resultsPath)
  say()
  say("Six steps, of which four ask something of you. They take about four minutes.")
  say("Each step says what to do. Read it before you press Return: the steps differ.")
  say()
  record("# What a Touch ID prompt does for keys of the Secure Enclave")
  record("date: \(ISO8601DateFormatter().string(from: Date()))")
  record("system: macOS \(ProcessInfo.processInfo.operatingSystemVersionString)")
  record("this is \(Probe.build), and the keys were made by the other build")

  say()
  say("=== Step 1 of 6: one approval ===")
  say("A Touch ID dialog comes up.")
  say("  -> Read it BEFORE you touch the sensor. It holds a number of three digits, which you are asked for.")
  say("  -> Then touch the sensor.")
  record("## 1. One approval, asked for ahead, and three values")
  let code = Int.random(in: 100...999)
  let approved = LAContext()
  _ = try askAheadUntil(
    approved: true, again: "That was not approved. This step needs a touch.",
    reason: "read the made-up item probe/one (code \(code))", context: { approved })
  let approvedAt = DispatchTime.now().uptimeNanoseconds
  approved.interactionNotAllowed = true
  for number in 1...3 {
    record("value \(number), with no further dialog allowed: \(attempt(number, files, approved).summary)")
  }
  let typed = ask(
    "Which number of three digits did the dialog hold? (Press Return alone if it held none.)",
    as: "the number that the person typed")
  record(
    "the reason held the number \(code): "
      + (typed == String(code) ? "it was typed back, so the dialog shows the reason" : "it was NOT typed back"))
  _ = ask(
    "What did the dialog say? Type its words, or press Return to leave this out.", as: "the dialog, as typed")

  say()
  say("=== Step 2 of 6: a second context, and Cancel ===")
  say("Another dialog comes up, since an approval does not carry over to a new context.")
  say("  -> Do NOT touch the sensor.")
  say("  -> Press the dialog's Cancel button.")
  record("## 2. A second context asks again, and is cancelled")
  _ = try askAheadUntil(
    approved: false, again: "That was approved with a touch. This step needs the Cancel button.",
    reason: "run a test: press Cancel, do not touch", context: { LAContext() })

  say()
  say("=== Step 3 of 6: nobody answers ===")
  say("Another dialog comes up.")
  say("  -> Do nothing at all: no touch, no click. After 8 seconds the program takes the dialog down.")
  record("## 3. Nobody answers: the context is invalidated after 8 s")
  _ = try askAheadUntil(
    approved: false, again: "That was approved with a touch. This step needs you to do nothing.",
    reason: "run a test: do nothing and wait", givingUpAfter: unansweredLimit, context: { LAContext() })
  _ = ask("Did the dialog go away by itself? (y/n)", as: "the dialog went away by itself")

  say()
  say("=== Step 4 of 6: no approval, and no dialog allowed ===")
  say("Nothing to do: no dialog should come up.")
  record("## 4. A new context that may show no dialog")
  let silent = LAContext()
  silent.interactionNotAllowed = true
  record("value 1: \(attempt(1, files, silent).summary)")

  say()
  say("=== Step 5 of 6: the approval of step 1, later ===")
  say("Nothing to do.")
  record("## 5. The approval of step 1, later")
  record("\(seconds(since: approvedAt)) after the approval: value 2: \(attempt(2, files, approved).summary)")

  say()
  say("=== Step 6 of 6: behind a locked screen ===")
  say("  -> Press Return, and then lock the screen within 10 seconds (Control-Command-Q).")
  say("  -> Leave it locked, and touch neither the sensor nor the keyboard.")
  say("  -> After about 30 seconds a sound plays three times. Unlock then.")
  say("     (If you hear nothing, unlock 45 seconds after you locked.)")
  record("## 6. Behind a locked screen")
  var measured = false
  for round in 1...3 {
    waitForReturn()
    Thread.sleep(forTimeInterval: 10)
    guard screenIsLocked() else {
      record("try \(round): the screen was not locked after 10 s")
      say("The screen was not locked." + (round < 3 ? " Once more, please: Return, then lock." : ""))
      continue
    }
    record("try \(round): the screen is locked")
    let before = seconds(since: approvedAt)
    record("the context approved \(before) before: value 3: \(attempt(3, files, approved).summary)")
    let quiet = LAContext()
    quiet.interactionNotAllowed = true
    record("a new context that may show no dialog: value 1: \(attempt(1, files, quiet).summary)")
    let asked = try askAhead(LAContext(), reason: "run a test behind a locked screen", givingUpAfter: unansweredLimit)
    record("a new context that asks ahead, given up after 8 s: \(asked.summary)")
    record("the screen is locked: \(screenIsLocked())")
    let direct = attemptGivingUp(after: unansweredLimit, 1, files, LAContext())
    record("a new context that does not ask ahead, given up after 8 s: value 1: \(direct.summary)")
    record("the screen is locked: \(screenIsLocked())")
    playEndSound()
    measured = true
    break
  }
  if measured {
    waitForReturn("Press Return when you have unlocked the screen.")
    _ = ask("Was a dialog of this program up when you unlocked? (y/n)", as: "a dialog was up after the unlock")
    record(
      "after the unlock, \(seconds(since: approvedAt)) after the approval: value 1: "
        + attempt(1, files, approved).summary)
  }
  approved.invalidate()
  record("## The approval, given up")
  record("after the context was invalidated: value 1: \(attempt(1, files, approved).summary)")
  say()
  say("Done. Thank you.")
}
