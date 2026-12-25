# Casca web para iOS

Um aplicativo de iPhone e iPad (iOS 16.4 ou mais novo) que só abre uma página que vem dentro dele,
num endereço próprio e seguro (`<esquema>://localhost/`): câmera, WebCodecs e workers funcionam.
A página ganha uma ponte para salvar na galeria, compartilhar, manter a tela ligada e abrir os
Ajustes (`Sources/Bridge.swift`).

- `./build.sh device|simulator <saída> [pasta com www/ e shell.json]` compila no macOS com o Xcode.
- `shell.json`: `scheme`, `policy` (Content-Security-Policy), `dark`, `light`, `inspectable`.
- `test/`: a página de teste que o GitHub Actions abre duas vezes no simulador.

Licença MIT.
