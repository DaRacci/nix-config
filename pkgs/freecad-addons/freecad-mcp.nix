{
  lib,
  buildPythonApplication,
  fetchFromGitHub,
  hatchling,
  anyio,
  certifi,
  mcp,
  pyjwt,
  pydantic,
  validators,
}:
buildPythonApplication (_finalAttrs: {
  pname = "freecad-mcp";
  version = "0.1.33";
  pyproject = true;

  src = fetchFromGitHub {
    owner = "neka-nat";
    repo = "freecad-mcp";
    rev = "72ec8af8c2dd44455532c2aed643e93ff9cb7512";
    hash = "sha256-WdQmclRIo+WxQqwe8oonG09Q6fFpVkm7Xy8WBgGGXCc=";
  };

  build-system = [ hatchling ];

  dependencies = [
    anyio
    certifi
    mcp
    pyjwt
    pydantic
    validators
  ]
  ++ mcp.optional-dependencies.cli;

  doCheck = false;

  pythonImportsCheck = [ "freecad_mcp" ];

  postInstall = ''
    mkdir -p "$out/share/freecad/Mod"
    cp -a -- addon/FreeCADMCP "$out/share/freecad/Mod/FreeCADMCP"
  '';

  passthru.freecadAddon = "${placeholder "out"}/share/freecad/Mod/FreeCADMCP";

  meta = {
    description = "MCP server and FreeCAD addon for controlling FreeCAD from MCP clients";
    homepage = "https://github.com/neka-nat/freecad-mcp";
    license = lib.licenses.mit;
    mainProgram = "freecad-mcp";
    platforms = lib.platforms.linux;
  };
})
