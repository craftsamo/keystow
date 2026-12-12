class Keystow < Formula
  desc "Developer secrets in a keychain of its own, injected into launched commands"
  homepage "https://github.com/craftsamo/keystow"
  url "@URL@"
  sha256 "@SHA256@"
  license "Apache-2.0"

  depends_on macos: :tahoe

  uses_from_macos "swift" => :build

  deny_network_access!

  def fetch
    # SwiftPM's own sandbox cannot nest inside the one that Homebrew builds in.
    system "swift", "package", "resolve", "--disable-sandbox"
  end

  def install
    system "swift", "build", *std_swift_args, "--product", "keystow"
    bin.install ".build/release/keystow"
  end

  test do
    assert_equal version.to_s, shell_output("#{bin}/keystow --version").strip
    assert_match "USAGE: keystow", shell_output("#{bin}/keystow help")
  end
end
