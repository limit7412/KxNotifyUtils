require "../spec_helper"
require "../../src/mdns/packet"

private SERVICE  = "_kxnotifyutils._tcp.local"
private INSTANCE = "KxNotifyUtils._kxnotifyutils._tcp.local"

describe Mdns do
  describe ".query" do
    it "PTR を 1 問だけ、ユニキャストの応答を求めて問う" do
      questions = Mdns.questions(Mdns.query(SERVICE))

      questions.size.should eq 1
      questions[0].name.should eq SERVICE
      questions[0].type.should eq Mdns::TYPE_PTR
      questions[0].unicast.should be_true
    end
  end

  describe ".questions" do
    it "応答からは何も返さない" do
      packet = Mdns.announcement(SERVICE, INSTANCE, "frame.local", 42071, ["version=1.0.0"])

      Mdns.questions(packet).should be_empty
    end

    it "崩れたパケットからは何も返さない" do
      query = Mdns.query(SERVICE)

      (0...query.size).each { |size| Mdns.questions(query[0, size]).should be_empty }
    end
  end

  describe ".announcement" do
    it "名乗ったポートを find_port で読める" do
      packet = Mdns.announcement(SERVICE, INSTANCE, "frame.local", 42071, ["version=1.0.0"])

      Mdns.find_port(packet, INSTANCE).should eq 42071
    end

    it "名前の大文字と小文字が違っても読める" do
      packet = Mdns.announcement(SERVICE, INSTANCE, "frame.local", 42071, [] of String)

      Mdns.find_port(packet, INSTANCE.downcase).should eq 42071
    end

    it "別のインスタンスのポートは読まない" do
      packet = Mdns.announcement(SERVICE, "Other.#{SERVICE}", "frame.local", 42071, [] of String)

      Mdns.find_port(packet, INSTANCE).should be_nil
    end

    it "途中で切れた応答からは読まない" do
      packet = Mdns.announcement(SERVICE, INSTANCE, "frame.local", 42071, ["version=1.0.0"])

      Mdns.find_port(packet[0, 40], INSTANCE).should be_nil
    end

    it "63 バイトを超えるラベルは組み立てない" do
      expect_raises(ArgumentError) do
        Mdns.announcement(SERVICE, INSTANCE, "#{"a" * 64}.local", 42071, [] of String)
      end
    end
  end
end
