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

## King TV para Android TV

O projeto Android fica em `android/`, com interface horizontal navegável pelo controle remoto e tela inicial de ativação. O código do aparelho é um UUID persistido na instalação; não é o MAC físico, que o Android moderno pode ocultar ou aleatorizar. Reinstalar ou limpar os dados gera um código novo.

Configure `android/local.properties` (não versionado):

```properties
supabase.url=https://SEU-PROJETO.supabase.co
supabase.anonKey=SUA_CHAVE_ANON
```

Compile com Gradle 8.9, Android SDK 35 e Java 17:

```powershell
gradle -p android assembleDebug
```

## Ativação e app iOS administrativo

O backend do Supabase está em `supabase/migrations/`. Vincule o CLI ao projeto e aplique a migration com `supabase db push`. Crie um usuário administrativo no Supabase Auth e autorize-o:

```sql
insert into public.activation_admins (user_id) values ('UUID_DO_USUARIO_AUTH');
```

Configure `SUPABASE_URL` e `SUPABASE_ANON_KEY` nas build settings do target `KingTVAdmin` ou nos secrets homônimos do GitHub Actions (a chave anon é pública; nunca coloque a service-role key nos apps). Gere o projeto com `xcodegen generate` e compile o scheme `KingTVAdmin`. O painel lista os dispositivos que abriram o King TV, ativa por 1 dia, 7 dias, 1 mês ou 1 ano, soma renovações à validade vigente e bloqueia aparelhos. As operações administrativas são verificadas no Postgres por `activation_admins`.

O fluxo de licenciamento é implementado ponta a ponta. A reprodução IPTV (M3U/Xtream), que existe na versão iOS atual, ainda precisa ser portada para Android antes de a TV mostrar canais após a ativação.

## Projeto
O `.xcodeproj` é gerado pelo [XcodeGen](https://github.com/yonaskolb/XcodeGen) a partir do `project.yml`
(`xcodegen generate`). Ícone e logo: `python tools/make_icons.py <logo.png> App/Resources/Assets.xcassets`.
