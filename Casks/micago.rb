cask "micago" do
  version "0.99.9"
  sha256 "ae553b65ef7428ed1b0fdb1d40dce71b42db0e0e44ef34a1faa49635fb6578db"

  url "https://github.com/cinmou/micaGO/releases/download/v#{version}/micaGO-#{version}-Mac.dmg"
  name "micaGO Companion"
  desc "Connects your devices to Messages on your Mac"
  homepage "https://github.com/cinmou/micaGO"

  auto_updates true
  depends_on macos: :ventura

  app "micaGO Companion.app"
end
