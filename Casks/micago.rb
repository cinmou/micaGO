cask "micago" do
  version "0.99.9"
  sha256 "dec906a2d66110de8794a3aa9c66b3322117ccb6f14daca9b67a52c5417bf895"

  url "https://github.com/cinmou/micaGO/releases/download/v#{version}/micaGO-#{version}-Mac.dmg"
  name "micaGO Companion"
  desc "Connects your devices to Messages on your Mac"
  homepage "https://github.com/cinmou/micaGO"

  auto_updates true
  depends_on macos: :ventura

  app "micaGO Companion.app"
end
