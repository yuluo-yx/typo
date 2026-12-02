# This project tap distributes prebuilt binaries from tagged releases.
class Typo < Formula
  desc "Command auto-correction tool"
  homepage "https://github.com/yuluo-yx/typo"
  license "MIT"

  if OS.mac? && Hardware::CPU.arm?
    url "https://github.com/yuluo-yx/typo/releases/download/v1.10.1/typo-darwin-arm64", using: :nounzip
    sha256 "c9ead8029f16e251e3cf32d3e6afeebdc3ff1f1ced7b3c61674c06e7bdd76740"
  elsif OS.mac?
    url "https://github.com/yuluo-yx/typo/releases/download/v1.10.1/typo-darwin-amd64", using: :nounzip
    sha256 "ade80f5b1240d84fce972aeff1b5e9ed5d55545d36cb0cf1368fa96a54bcacaa"
  elsif OS.linux? && Hardware::CPU.arm?
    url "https://github.com/yuluo-yx/typo/releases/download/v1.10.1/typo-linux-arm64", using: :nounzip
    sha256 "b29e7507d8a867b2da928d7a9fcc524fb46fca64ee8c62d87cdafc94187b4d67"
  elsif OS.linux?
    url "https://github.com/yuluo-yx/typo/releases/download/v1.10.1/typo-linux-amd64", using: :nounzip
    sha256 "c88b06cae70deb83585743efc51e40b12474acdff7e6b8c645ce0deac122d7b0"
  end

  def install
    binary = Dir["typo-*"].find { |path| File.file?(path) }
    odie "Release binary was not downloaded" if binary.nil?

    chmod 0755, binary
    bin.install binary => "typo"
  end

  test do
    assert_match "typo #{version}", shell_output("#{bin}/typo version")
    assert_equal "git status", shell_output("#{bin}/typo fix 'gut status'").strip
  end
end
