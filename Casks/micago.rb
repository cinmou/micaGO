cask "micago" do
  version "1.1.0"
  sha256 "fec3c316901cf840ab3683e19dd2a81f98021aeda555630651e030d458a2bc8f"

  url "https://github.com/cinmou/micaGO/releases/download/v#{version}/micaGO-#{version}-Mac.dmg"
  name "micaGO Companion"
  desc "Connects your devices to Messages on your Mac"
  homepage "https://github.com/cinmou/micaGO"

  auto_updates true
  depends_on macos: :ventura

  app "micaGO Companion.app"
end
