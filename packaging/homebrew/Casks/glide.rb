cask "glide" do
  version "0.2.0"
  sha256 "0000000000000000000000000000000000000000000000000000000000000000"

  url "https://github.com/heyglide/glide/releases/download/v#{version}/Glide-#{version}-arm64.zip"
  name "Glide"
  desc "AI agent that sees the screen, then clicks and types for you"
  homepage "https://heyglide.github.io/glide/"

  livecheck do
    url :url
    strategy :github_latest
  end

  auto_updates true
  depends_on arch: :arm64
  depends_on macos: :tahoe

  app "Glide.app"

  # Glide is signed ad hoc and not notarized: clear the quarantine flag so Gatekeeper lets it open.
  postflight_steps do
    run "/usr/bin/xattr", args: ["-dr", "com.apple.quarantine", "{{appdir}}/Glide.app"]
  end

  uninstall quit: "app.glide.mac"

  zap trash: [
    "~/Library/Application Support/Glide",
    "~/Library/Caches/app.glide.mac",
    "~/Library/HTTPStorages/app.glide.mac",
    "~/Library/Logs/Glide",
    "~/Library/Preferences/app.glide.mac.plist",
    "~/Library/Saved Application State/app.glide.mac.savedState",
  ]

  caveats <<~EOS
    Glide needs two permissions to work. Grant them in
    System Settings > Privacy & Security:

      Accessibility     lets Glide move its cursor, click and type
      Screen Recording  lets Glide see the screen

    macOS asks for both on first launch. Ad hoc signed builds can lose these
    grants after an upgrade: if Glide stops responding, remove Glide from both
    lists, then add it again.

    Push to talk also asks for Microphone and Speech Recognition access.
  EOS
end
