{
  pkgs,
  config,
  ...
}: {
  home.pointerCursor = let
    getFrom = url: hash: name: {
      enable = true;
      gtk.enable = true;
      x11.enable = true;
      name = name;
      size = config.i3scaling.cursorSize;
      package = pkgs.runCommand "moveUp" {} ''
        mkdir -p $out/share/icons
        ln -s ${pkgs.fetchzip {
          url = url;
          hash = hash;
        }} $out/share/icons/${name}
      '';
    };
  in
    getFrom
    # https://www.pling.com/browse?cat=107&ord=latest
    # nix-prefetch-url --unpack and then nix hash to-sri --type sha256 <hash>
    "https://gitlab.com/-/project/6703061/uploads/71144f0c1abaed7824804bf23bad0a88/Hackneyed-Dark-0.9.3-right-handed.tar.bz2"
    "sha256-+QSzSzKQS9IQT3tQ9tG0of34tUnrBMJzxgb/zggqYJk="
    "Hackneyed";
}
