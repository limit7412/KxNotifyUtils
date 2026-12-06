require "../mdns/packet"

module OyasumiVR
  # OSCQuery サーバを mDNS で探すための、問い合わせと応答の読み取り（issue #54）。
  #
  # パケットの組み立てと解析そのものは ::Mdns が持つ。ここは OyasumiVR の名前を決めるだけである。
  #
  # OyasumiVR は版によって "OyasumiVR" と、小文字にした "oyasumivr" のどちらでも名乗る。
  # 名前の比較は ::Mdns が大文字と小文字を区別せずに行う。
  module Mdns
    SERVICE  = "_oscjson._tcp.local"
    INSTANCE = "oyasumivr.#{SERVICE}"

    # `_oscjson._tcp.local` の PTR を問う 1 問だけのパケット。
    def self.query : Bytes
      ::Mdns.query(SERVICE)
    end

    # 応答から instance の SRV レコードを探し、そのポートを返す。無ければ nil を返す。
    #
    # 同じ種別には VRChat なども応えるため、ポートはインスタンス名で選ぶ。
    def self.find_port(packet : Bytes, instance : String = INSTANCE) : Int32?
      ::Mdns.find_port(packet, instance)
    end
  end
end
