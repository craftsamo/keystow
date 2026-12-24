import Darwin
import Testing

@testable import KeystowLaunch

/// Where a process stands in the tree of processes. The trees here are made up.
@Suite struct ProcessPlaceTests {
  /// The place of `process`, where `parents` gives the parent of every process that can be read.
  private func place(of process: pid_t, _ parents: [pid_t: pid_t]) -> String {
    ProcessPlace.place(of: process, parent: { parents[$0] }, itself: { "itself" })
  }

  @Test func countsTheAncestorsUpToTheFirstProcess() {
    #expect(place(of: 5, [5: 1]) == "1")
    #expect(place(of: 7, [7: 5, 5: 1]) == "2")
    #expect(place(of: 9, [9: 7, 7: 5, 5: 1]) == "3")
  }

  @Test func givesTheFirstProcessNone() {
    #expect(place(of: 1, [1: 0]) == "0")
  }

  @Test func givesTheProcessItselfWhenNotEvenItsParentCanBeRead() {
    #expect(place(of: 5, [5: 4]) == "itself")
    #expect(place(of: 5, [:]) == "itself")
  }

  @Test func countsUpToAnAncestorThatCannotBeRead() {
    #expect(place(of: 9, [9: 7, 7: 5]) == "1")
    #expect(place(of: 9, [9: 7, 7: 5, 5: 4]) == "2")
  }

  @Test func endsAWalkThatGoesInACircle() {
    #expect(place(of: 5, [5: 4, 4: 3, 3: 4]) == "itself")
    #expect(place(of: 5, [5: 4, 4: 5]) == "itself")
  }

  @Test func countsADeepTree() {
    var parents: [pid_t: pid_t] = [:]
    for number in pid_t(2)...5000 { parents[number] = number - 1 }
    #expect(place(of: 5000, parents) == "4999")
  }

  // The parent of a shell in a terminal is `login`, a process of root, as the first process is.
  @Test func readsTheParentOfAProcessOfRoot() {
    #expect(ProcessPlace.parent(of: 1) == 0)
    #expect(ProcessPlace.parent(of: getpid()) == getppid())
  }
}
