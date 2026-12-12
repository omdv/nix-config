{pkgs, ...}: {
  programs.bat = {
    enable = true;
    config.theme = "Dracula";
    themes = {
      dracula = {
        src = pkgs.fetchFromGitHub {
          owner = "dracula";
          repo = "sublime";
          rev = "d490b57c08f3d110ff61a07ec6edcc1ed9e24a63";
          hash = "sha256-7veVVrLPW3T7KkkelDmgPW5kp+b12naKSKwCXBgjL1k=";
        };
        file = "Dracula.tmTheme";
      };
    };
    syntaxes = {
      markdown = {
        src = pkgs.fetchFromGitHub {
          owner = "SublimeText-Markdown";
          repo = "MarkdownEditing";
          rev = "4107-3.6.5";
          hash = "sha256-arQ2t9U6sDkpbs1WkitsC8+eIJIZqS2J9dH5u+rCiPc=";
        };
        file = "syntaxes/Markdown.sublime-syntax";
      };
    };
  };
}
