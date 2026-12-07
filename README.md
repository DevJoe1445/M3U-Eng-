# Diamond TV

Reprodutor de listas **M3U/M3U8** e servidores **Xtream (DNS + usuário + senha)** para iPhone/iPad, em SwiftUI + AVPlayer.

O app não traz nenhum canal: o usuário adiciona as próprias listas.

## Funções
- Entrar por URL M3U, arquivo `.m3u` do iPhone ou **Login por DNS** (Xtream Codes)
- Início com destaques, categorias e canais em destaque
- TV ao Vivo, Filmes e Séries (temporadas e episódios), busca e filtros por categoria
- Player com tela cheia, Picture-in-Picture, AirPlay, "Agora / Próximo programa" (EPG Xtream)
- Favoritos e histórico por lista
- Configurações: validade da lista, conexões, qualidade de vídeo, MAC do aparelho (para futura ativação), listas salvas

## Como gerar o IPA
O build roda no GitHub Actions (Mac na nuvem) — não precisa de Mac nem de conta de desenvolvedor.

1. Todo `push` na `main` (ou **Actions → Gerar IPA → Run workflow**) compila sem assinatura.
2. O `DiamondTV.ipa` sai na release **ipa-latest**:
   `https://github.com/DevJoe1445/M3U-Eng-/releases/download/ipa-latest/DiamondTV.ipa`
3. Instale pelo Sideloadly (ou AltStore) com seu Apple ID; com Apple ID grátis o app vale 7 dias e precisa ser reinstalado.

Se o build falhar, o log fica na release **build-log**.

## Projeto
O `.xcodeproj` é gerado pelo [XcodeGen](https://github.com/yonaskolb/XcodeGen) a partir do `project.yml`
(`xcodegen generate`). Ícone e logo: `python tools/make_icons.py <logo.png> App/Resources/Assets.xcassets`.
