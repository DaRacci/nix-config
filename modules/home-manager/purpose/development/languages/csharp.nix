{
  config,
  pkgs,
  lib,
  ...
}:
import ./mkLanguage.nix {
  inherit config pkgs lib;
  name = "csharp";

  treesitterPackages = [ pkgs.tree-sitter-grammars.tree-sitter-c-sharp ];

  lsp = [
    {
      name = "roslyn";
      package = pkgs.roslyn-ls;
      binary = "Microsoft.CodeAnalysis.LanguageServer";
      args = [ "--stdio" ];
      filetypes = [ ".cs" ];
      editors.zed.binary = {
        path = "Microsoft.CodeAnalysis.LanguageServer";
        arguments = [
          "--stdio"
          "--autoLoadProjects"
        ];
      };
    }
  ];

  formatters = [
    {
      name = "csharpier";
      package = pkgs.csharpier;
      args = [ "--write-stdout" ];
      filetypes = [ ".cs" ];
    }
  ];

  editors.vscode = {
    profile = "dotnet";
    extensions = [
      "ms-dotnettools.csharp"
      "ms-dotnettools.csdevkit"
      "ms-dotnettools.vscode-dotnet-runtime"
    ];
  };
}
