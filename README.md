# Psicopata

Livro de registros de PvP para o **World of Warcraft Forever**. Conta os jogadores que você abate e os que te derrotam, com honra, dano causado e vítima preferida, e avisa a guilda ou o seu canal a cada abate ou derrota.

Criado por **CLAD Holland**.

| | |
|---|---|
| Versão | 1.4.0 |
| Cliente | WoW Forever (Interface 16001) |
| Idioma | Português do Brasil |
| Licença | MIT |

## Recursos

- **Livro de registros** (`/psicopata`): abates, golpes fatais, derrotas para jogadores e dano causado. A janela mostra os 5 últimos abates, a vítima preferida (a combinação de raça e classe que você mais abate), o quadro de honra e uma pizza de abates ou de dano, por raça ou por classe.
- **Total, Semana e Dia**: todo número tem as três visões. A semana começa na segunda-feira às 00:00 e o dia às 00:00, no horário local.
- **Honra**: cada abate é *honrado* (deu honra) ou *desonrado* (não deu). Com mais de 95% de abates honrados, a janela mostra "Você Honra a Horda" ou "Você Honra a Aliança", conforme a sua facção.
- **Placar no tooltip**: ao pousar o mouse sobre um jogador, aparece quantas vezes você o abateu e quantas vezes ele te derrotou (sempre o total).
- **Avisos no chat**: a cada abate ou derrota, uma frase vai para a guilda e/ou para o seu canal, escolhido pelo nome (por exemplo `clad`):

  > Fulano (Sacerdote, nível 39) matou um Beltrano no mapa Arathi Highlands (45.2, 60.1).

  > Foi derrotado por Beltrano (Guerreiro, nível 40) no mapa Arathi Highlands (45.2, 60.1).

  Abates seguidos no mesmo mapa entram na mesma frase: "matou um Fulano, um Beltrano (2x) e uma Ciclana no mapa ...".
- **Avisos escondidos**: quem do seu canal também tem o Psicopata recebe os avisos na hora, sem Enter, até em combate. Aparecem assim: `[Psicopata] Nome Sobrenome: frase`.
- **Amigo na mira**: toca um som quando você seleciona um jogador da facção inimiga que está na sua lista de amigos (do personagem ou da Battle.net).
- **Botão no minimapa** e no compartimento de addons: o clique abre o livro e o clique direito abre as opções. O botão também aparece em barras que mostram "launchers" do LibDataBroker, como os datatexts do ElvUI.

Campos de batalha e arenas ficam de fora: nada que acontece neles conta.

### Termos

- **Abate**: jogador derrotado com a sua participação (golpe final seu ou do seu ajudante, golpe final de alguém do grupo num alvo que você enfrentava, ou honra recebida por um alvo seu).
- **Golpe fatal**: abate em que o golpe final foi seu (ou do seu ajudante).
- **Honrado / desonrado**: o abate deu ou não deu honra.

## Instalação

1. Baixe o `Psicopata-1.4.0.zip` em [Releases](https://github.com/Holland1985/Psicopata/releases/latest).
2. Extraia o arquivo dentro de `World of Warcraft\_forever_\Interface\AddOns`. O resultado deve ser `AddOns\Psicopata\Psicopata.toc`.
3. Se o jogo estava aberto, feche-o por completo e abra de novo: um `/reload` não carrega arquivos novos.

Também dá para instalar com o git, de dentro da pasta `AddOns`:

```
git clone https://github.com/Holland1985/Psicopata.git
```

## Avisos no chat

Os avisos de abate e de derrota vêm desligados. Ligue-os no menu de opções e escolha o destino: guilda, o seu canal, ou os dois.

Nos reinos oficiais do Forever o jogo não deixa um addon enviar mensagens de chat sozinho. Por isso o Psicopata coloca a frase pronta na caixa de chat e o seu **Enter** a envia. Isso só acontece fora de combate, com o personagem parado e sem outra caixa de texto em uso; se um combate começar, a frase volta para a fila e espera. Abates seguidos se juntam na frase que ainda espera, para pedir menos Enters.

Os **avisos escondidos** não precisam de Enter: vão como mensagens de addon para os membros do seu canal que também têm o Psicopata. Para isso você precisa estar no canal. Use `/psicopata quem` para ver quem foi encontrado.

## Comandos

`/psicopata` ou `/psico`:

| Comando | O que faz |
|---|---|
| `/psicopata` | abre ou fecha o livro de registros |
| `/psicopata opcoes` | abre o menu de opções |
| `/psicopata quem` | mostra quem do seu canal tem o Psicopata e procura de novo |
| `/psicopata minimapa` | mostra ou esconde o botão do minimapa |
| `/psicopata tooltip` | liga ou desliga o placar no tooltip |
| `/psicopata avisos` | liga ou desliga o placar no seu chat a cada abate ou derrota (só você vê) |
| `/psicopata honra` | conta todo abate honroso, mesmo sem ter sido o seu alvo |
| `/psicopata som` | liga ou desliga o som do amigo na mira |
| `/psicopata som teste` | toca o som agora, para conferir o arquivo |
| `/psicopata status` | mostra os totais e o que o addon recebeu do jogo |
| `/psicopata dano` | mostra o que o medidor de dano do jogo registrou na última luta |
| `/psicopata debug` | mostra no chat cada evento recebido |
| `/psicopata salvar` | recarrega a interface, o que grava o log no disco |
| `/psicopata diag` | roda o diagnóstico e o autoteste de novo |
| `/psicopata log limpar` | apaga o log de erros e testes |
| `/psicopata reset mortes confirmar` | zera só as derrotas (os abates ficam) |
| `/psicopata reset confirmar` | apaga todos os registros do personagem |

O menu de opções também abre pelo botão **Opções** da janela, pelo clique direito no botão do minimapa e em **Esc > Opções > AddOns > Psicopata**.

## Como funciona

O Forever fecha o log de combate para os addons, então os dados vêm de outras fontes:

- **Abates**: o evento `PARTY_KILL` (golpe final) e a linha de honra do chat.
- **Honra**: o primeiro sinal que chegar entre a linha de honra do chat, o contador de abates honrosos do dia, o texto de combate "+N Honra", a moeda de honra e a barra de honra.
- **Derrotas**: a recapitulação de morte (`C_DeathRecap`) e, se ela não responder, o jogador hostil que estava com você como alvo.
- **Dano**: o medidor de dano do próprio jogo (`C_DamageMeter`), lido logo depois de cada luta. Em grupo, só entra a parte que dá para atribuir a você.
- **Raça, classe e nível**: das unidades vistas (alvo, mouse, placas de nome).

Tudo o que o cliente entrega como "valor secreto" é ignorado.

## Diagnóstico

O Psicopata grava um log (erros, autoteste e rastro) na variável salva `PsicopataLog`. O jogo só escreve o arquivo no disco quando a interface recarrega (`/psicopata salvar`), quando você troca de personagem ou quando sai do jogo.

Para ler o log, use o `Tools\lerlog.py` (precisa do Python 3). Dentro da pasta do addon, ele acha sozinho o arquivo `WTF\Account\<conta>\SavedVariables\Psicopata.lua`:

```
python -I Tools\lerlog.py                  # sessão mais recente
python -I Tools\lerlog.py --sessao 2       # outra sessão (1 = a mais antiga)
python -I Tools\lerlog.py --tudo           # rastro e autoteste completos
python -I Tools\lerlog.py --arquivo X.lua  # outro arquivo
```

## Dados salvos

- `PsicopataCharDB`: os registros, separados por personagem.
- `PsicopataLog`: o log de diagnóstico, da conta inteira.

## Licença

O código do Psicopata é distribuído sob a licença MIT: veja o arquivo [LICENSE](LICENSE).

As bibliotecas da pasta `Libs` (LibStub, CallbackHandler-1.0, LibDataBroker-1.1 e LibDBIcon-1.0) pertencem aos seus autores e seguem as próprias licenças.

O histórico de versões está em [CHANGELOG.md](CHANGELOG.md).
