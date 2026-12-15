cask "micago" do
  version "0.99.9"
  sha256 "2bbebe5259bfa5a1de09993d5c84d5501bf7dcd00ab32d0190a441e756601855"

  url "https://github.com/cinmou/micaGO/releases/download/v#{version}/micaGO-#{version}-Mac.dmg"
  name "micaGO Companion"
  desc "Connects your devices to Messages on your Mac"
  homepage "https://github.com/cinmou/micaGO"

  auto_updates true
  depends_on macos: :ventura

  app "micaGO Companion.app"
end
