module Dashboard
  # 画素を GPU のテクスチャへ載せる手段。
  #
  # SteamVR へ画面を渡す方法は 2 つある。画素をそのまま渡す方法（SetOverlayRaw）と、
  # テクスチャを渡す方法（SetOverlayTexture）である。
  # 前者は、渡し直すたびにタブが 1 フレームほど消える。同じテクスチャを書き換えて渡す後者では消えない。
  # この抽象は後者のために、書き換えられるテクスチャを 1 枚持つ。
  abstract class TextureUploader
    # 画素（上の行から順の RGBA）を載せ、テクスチャ（Direct3D 11 なら ID3D11Texture2D*）を返す。
    # 載せられなければ nil を返す。同じ大きさで呼ぶ間は、同じテクスチャを返す。
    abstract def upload(pixels : Bytes, width : Int32, height : Int32) : Void*?
  end
end
