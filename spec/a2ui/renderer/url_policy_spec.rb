# frozen_string_literal: true

RSpec.describe A2ui::Renderer::UrlPolicy do
  describe ".media" do
    it "loads http, https, media data URLs and relative paths" do
      %w[https://example.com/a.png http://example.com data:image/png;base64,AAAA data:video/mp4;base64,AAAA /a.png img/a.png]
        .each { |url| expect(described_class.media(url)).to eq(url) }
    end

    it "blocks other schemes, SVG data, another host and anything a parser would rewrite" do
      [ "javascript:alert(1)", "file:///etc/passwd", "data:text/html,<script>", "data:image/svg+xml,<svg>", "//evil.example/a.png",
        "https:evil.example", "https://good.example@evil.example", "ht\ttps://evil.example", "/\\evil.example", " https://example.com",
        "", nil ].each { |url| expect(described_class.media(url)).to be_nil }
    end
  end

  describe ".navigation" do
    it "opens http, https, mailto and tel" do
      %w[https://example.com/docs http://example.com mailto:ada@example.com tel:+15550100]
        .each { |url| expect(described_class.navigation(url)).to eq(url) }
    end

    it "blocks relative URLs, other schemes and userinfo" do
      %w[/docs docs //evil.example javascript:alert(1) data:text/html,x https://good.example@evil.example]
        .each { |url| expect(described_class.navigation(url)).to be_nil }
    end
  end
end
