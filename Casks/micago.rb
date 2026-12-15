cask "micago" do
  version "0.99.9"
  sha256 "c49713c8ff2743a57cd0fedce634dec9945e02db5529f9e28402320d30d029a5"

  url "https://github.com/cinmou/micaGO/releases/download/v#{version}/micaGO-#{version}-Mac.dmg"
  name "micaGO Companion"
  desc "Connects your devices to Messages on your Mac"
  homepage "https://github.com/cinmou/micaGO"

  auto_updates true
  depends_on macos: :ventura

  app "micaGO Companion.app"
end
