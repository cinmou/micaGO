cask "micago" do
  version "0.99.9"
  sha256 "15cf781d3a33456f9d06021003997a0e9f684f5383327c1c32dac37c11343936"

  url "https://github.com/cinmou/micaGO/releases/download/v#{version}/micaGO-#{version}-Mac.dmg"
  name "micaGO Companion"
  desc "Connects your devices to Messages on your Mac"
  homepage "https://github.com/cinmou/micaGO"

  auto_updates true
  depends_on macos: :ventura

  app "micaGO Companion.app"
end
