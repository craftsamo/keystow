import Foundation
import KeystowCore
import KeystowTestSupport
import Testing

@testable import KeystowLaunch

/// What a launch passes on. Every store and every sandbox here is a throwaway one.
@Suite struct LaunchTests {
  private func launch(_ body: (LaunchSandbox, TestStore) throws -> Void) throws {
    try withGhSandbox(body)
  }

  private func decide(
    _ sandbox: LaunchSandbox, _ store: TestStore, environment: [String: String] = [:], in directory: String? = nil
  )
    -> LaunchDecision
  {
    Launch.decide(sandbox.context("gh", environment: environment, workingDirectory: directory, keeper: store.keeper))
  }

  @Test func passesAnItemNamedInSecrets() throws {
    try launch { sandbox, store in
      try store.addItem("acme/token")
      try sandbox.configure("[commands.gh.secrets]\nTOKEN = \"acme/token\"\n", store: store)
      let decision = decide(sandbox, store)
      #expect(decision.command == sandbox.bin + "/gh")
      #expect(decision.additions == ["TOKEN": fakeValue])
      #expect(decision.messages.isEmpty)
    }
  }

  @Test func passesTheDirectItemsOfAFolder() throws {
    try launch { sandbox, store in
      for name in ["acme/web/B", "acme/web/A", "acme/web/deep/C"] { try store.addItem(name) }
      try sandbox.configure("[commands.gh]\nfolders = [\"acme/web/\"]\n", store: store)
      let decision = decide(sandbox, store)
      #expect(decision.additionNames == ["A", "B"])
      #expect(decision.messages.isEmpty)
    }
  }

  @Test func passesASettingAndSortsTheAdditionsByName() throws {
    try launch { sandbox, store in
      try sandbox.configure("[commands.gh.settings]\nZED = \"z\"\nMODE = \"dev\"\nALPHA = \"\"\n", store: store)
      let decision = decide(sandbox, store)
      #expect(decision.additions == ["ZED": "z", "MODE": "dev", "ALPHA": ""])
      #expect(decision.additionNames == ["ALPHA", "MODE", "ZED"])
      #expect(decision.messages.isEmpty)
    }
  }

  @Test func laysTheRepositorysDeclarationOverTheCommandsOwn() throws {
    try launch { sandbox, store in
      try store.addItem("acme/token")
      try sandbox.configure(
        "[commands.gh.settings]\nMODE = \"entry\"\nOWN = \"own\"\n[commands.gh.secrets]\nTOKEN = \"acme/token\"\n",
        store: store)
      let outside = sandbox.directory + "/home"
      #expect(decide(sandbox, store, in: outside).additions == ["MODE": "entry", "OWN": "own", "TOKEN": fakeValue])

      try sandbox.declare("[settings]\nMODE = \"repo\"\nTHEIRS = \"theirs\"\n")
      #expect(
        decide(sandbox, store).additions == ["MODE": "repo", "OWN": "own", "THEIRS": "theirs", "TOKEN": fakeValue])
      #expect(decide(sandbox, store, in: outside).additions["MODE"] == "entry")
    }
  }

  @Test func passesNothingOfAnAllowedDeclarationThatARepositoryOnlyLinksTo() throws {
    try launch { sandbox, store in
      try store.addItem("acme/token")
      try sandbox.configure("[commands.gh]\n", store: store)
      let target = try sandbox.declare("[secrets]\nTOKEN = \"acme/token\"\n")
      let linking = sandbox.directory + "/linking"
      try FileManager.default.createDirectory(atPath: linking + "/.git", withIntermediateDirectories: true)
      try FileManager.default.createSymbolicLink(atPath: linking + "/keystow.toml", withDestinationPath: target)
      let file = try #require(Repository.find(from: linking)).declarationFile
      let decision = decide(sandbox, store, in: linking)
      #expect(decision.additions.isEmpty)
      #expect(
        decision.messages == ["keystow: \(file) is not allowed, so it is left out; run keystow allow to allow it"])
    }
  }

  @Test func leavesAVariableTheEnvironmentHoldsAloneAndNeverAsksForItsItem() throws {
    try launch { sandbox, store in
      try sandbox.configure(
        "[commands.gh.secrets]\nTOKEN = \"acme/missing\"\n[commands.gh.settings]\nMODE = \"x\"\n", store: store)
      let decision = decide(sandbox, store, environment: ["TOKEN": "", "MODE": "mine"])
      #expect(decision.command == sandbox.bin + "/gh")
      #expect(decision.additions.isEmpty && decision.messages.isEmpty)
      #expect(sandbox.keeperMakes == 0)
    }
  }

  @Test func passesAVariableThoughAnEntryOnlyLooksLikeItsName() throws {
    try launch { sandbox, store in
      try store.addItem("acme/token")
      try sandbox.configure("[commands.gh.secrets]\nTOKEN = \"acme/token\"\n", store: store)
      let decision = decide(sandbox, store, environment: [lookalike(of: "TOKEN"): "x"])
      #expect(decision.additions == ["TOKEN": fakeValue])
    }
  }

  @Test func leavesTheNamesOfDotenvFilesAlone() throws {
    try launch { sandbox, store in
      try sandbox.configure("[commands.gh.settings]\nROOT = \"a\"\nLOCAL = \"b\"\nFREE = \"c\"\n", store: store)
      try sandbox.write("export ROOT=1\n", to: sandbox.repo + "/.env")
      try sandbox.write("LOCAL: 2\n", to: sandbox.repo + "/sub/.env.local")
      #expect(decide(sandbox, store, in: sandbox.repo + "/sub").additions == ["FREE": "c"])
      #expect(decide(sandbox, store).additions == ["LOCAL": "b", "FREE": "c"])
    }
  }

  @Test(arguments: ["web", "\u{200D}web"])
  func passesNothingBelowAnInnerRepositoryThatDeclaresNothing(below: String) throws {
    try launch { sandbox, store in
      try store.addItem("acme/token")
      try sandbox.configure("[commands.gh]\n", store: store)
      try sandbox.declare("[secrets]\nTOKEN = \"acme/token\"\n")
      let inner = sandbox.repo + "/inner"
      for path in [inner + "/.git", inner + "/" + below] {
        try FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
      }
      #expect(decide(sandbox, store, in: inner + "/" + below).additions.isEmpty)
    }
  }

  @Test func takesNothingFromTheRepositoryWhenTheEntryDoesNotAskForIt() throws {
    try launch { sandbox, store in
      try sandbox.configure("[commands.gh]\nrepository = false\n[commands.gh.settings]\nOWN = \"own\"\n", store: store)
      try sandbox.declare("[settings]\nTHEIRS = \"theirs\"\n")
      try sandbox.write("OWN=1\n", to: sandbox.repo + "/.env")
      let decision = decide(sandbox, store)
      #expect(decision.additions == ["OWN": "own"])
      #expect(decision.allAdditionNames == ["KEYSTOW_PASSED", "OWN"])
      #expect(decision.messages.isEmpty)
    }
  }

  @Test func runsTheRealCommandAndNeverALinkToKeystow() throws {
    try launch { sandbox, store in
      try sandbox.configure("[commands.gh]\n", store: store)
      let other = sandbox.directory + "/other"
      try FileManager.default.createDirectory(atPath: other, withIntermediateDirectories: true)
      try FileManager.default.createSymbolicLink(
        atPath: other + "/gh", withDestinationPath: sandbox.prefix + "/keystow")
      let path = "\(sandbox.shims):\(other):\(sandbox.bin)"
      #expect(decide(sandbox, store, environment: ["PATH": path]).command == sandbox.bin + "/gh")
    }
  }

  @Test func searchesARelativePathEntryFromTheWorkingDirectory() throws {
    try launch { sandbox, store in
      try sandbox.configure("[commands.gh]\n", store: store)
      let relative = sandbox.directory + "/relbin"
      try FileManager.default.createDirectory(atPath: relative, withIntermediateDirectories: true)
      FileManager.default.createFile(atPath: relative + "/gh", contents: Data(), attributes: [.posixPermissions: 0o755])
      let decision = decide(sandbox, store, environment: ["PATH": "\(sandbox.shims):relbin"], in: sandbox.directory)
      #expect(decision.command == relative + "/gh")
    }
  }

  @Test func countsARequiredVariableThatIsSuppliedOrSetAsMet() throws {
    try launch { sandbox, store in
      try store.addItem("acme/token")
      try sandbox.configure(
        "[commands.gh]\nrequired = [\"TOKEN\", \"HELD\"]\n[commands.gh.secrets]\nTOKEN = \"acme/token\"\n", store: store
      )
      let decision = decide(sandbox, store, environment: ["HELD": "mine"])
      #expect(decision.command == sandbox.bin + "/gh")
      #expect(decision.additions == ["TOKEN": fakeValue])
      #expect(decision.messages.isEmpty)
    }
  }
}
