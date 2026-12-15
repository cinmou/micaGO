cask "micago" do
  version "0.99.9"
  sha256 "90a55d49ad9071bf294ae3cb2a3cac4f205df2b1b4417a906a22994d4e508fb8"

  url "https://github.com/cinmou/micaGO/releases/download/v#{version}/micaGO-#{version}-Mac.dmg"
  name "micaGO Companion"
  desc "Connects your devices to Messages on your Mac"
  homepage "https://github.com/cinmou/micaGO"

  auto_updates true
  depends_on macos: :ventura

  app "micaGO Companion.app"
end
