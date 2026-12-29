class UuClipboardFix < Formula
  desc "Restore clipboard images obscured by NetEase UU Remote file placeholders"
  homepage "https://github.com/whjstc/homebrew-tap#uu-clipboard-fix"
  url "https://raw.githubusercontent.com/whjstc/homebrew-tap/uu-clipboard-fix-v0.2.0/Tools/uu-clipboard-fix/uu-clipboard-fix.swift",
      using: :nounzip
  sha256 "0e904de431d5dc1dcf88a5d44217940ead7c10d6ef9cee2b16ecc3087f621224"

  depends_on :macos

  def install
    system "swiftc", "-parse-as-library", "-swift-version", "6", "-O",
           "uu-clipboard-fix.swift", "-o", "uu-clipboard-fix"
    bin.install "uu-clipboard-fix"
  end

  service do
    run [opt_bin/"uu-clipboard-fix"]
    keep_alive true
  end

  test do
    assert_match "Usage: uu-clipboard-fix", shell_output("#{bin}/uu-clipboard-fix --help")
  end
end
