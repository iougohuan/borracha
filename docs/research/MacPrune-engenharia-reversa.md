# MacPrune 2.2.0: engenharia reversa

Alvo: `MacPrune_2.2.0_aarch64.dmg`, analisado em 19/10/2026 só por **análise estática**. O app não foi executado.
O DMG foi montado somente leitura e o binário foi copiado para uma pasta temporária.

Legenda: **[O]** observado no artefato · **[I]** inferido · **[?]** desconhecido

Evidências do REA (CLI 6.7.0):
- `ev_47381eb4…f8e`: `inspect_rust_binary` (SHA-256 do binário `ce3bd7a5…47f0`)
- `ev_be9fcdf4…9b`: `analyze_javascript_application` sobre o frontend extraído

---

## 1. Identidade e empacotamento

| Item | Valor |
|---|---|
| Bundle ID | `com.macprune.cleaner`, versão 2.2.0, macOS mín. 10.13 [O] |
| Binário | um único Mach-O arm64 `MacOS/macprune` de 8,3 MB, sem Universal [O] |
| Assinatura | Developer ID "Sanjeev Maharjan (V8AQ38J56A)", Hardened Runtime, **notarizado** com ticket grampeado [O] |
| Entitlements | nenhum, então **não é sandboxed** [O] |
| Usage strings | Desktop, Documents, Downloads, Removable Volumes [O] |
| Autor | caminhos de build `/Users/sanjeevm/.cargo/...` [O] |

## 2. Stack

- **Tauri 2.12.1** (Rust + WebKit/WKWebView via `wry` 0.57 / `tao` 0.37) [O]
- Plugins: `tauri-plugin-updater`, `tauri-plugin-autostart` (login item via AppleScript, usando o crate `auto-launch`) e `tauri-plugin-opener` [O]
- Crates relevantes: `walkdir`, `rayon` (varredura paralela), `sysinfo` (CPU, memória e processos), `blake3` (hash de duplicados), `plist`, `glob`, `regex`, `osakit` (AppleScript), `reqwest`/`rustls`, `tray-icon`, `window-vibrancy`, `image` [O]
- Módulos Rust (paths de panic): `lib.rs`, `scanner.rs`, `categories.rs`, `cleaner.rs`, `fswalk.rs`, `disk_usage.rs`, `applications.rs`, `memory_info.rs`, `system_stats.rs`, `ai_usage.rs`, `tray.rs` [O]
- Frontend: **React + Redux Toolkit/Immer + Vite**, fontes Inter/Montserrat do Google Fonts, tema claro/escuro em `localStorage` [O]
- Os assets ficam embutidos no binário, comprimidos em brotli: `index.html`, `assets/x6k6-S9l.js` (740 KB), CSS, PNGs [O]. Extraídos com um parser do mapa de assets do Tauri.

## 3. Arquitetura

```
React (WKWebView) ──invoke("cmd", args)──▶ Rust (Tauri commands)
       ▲                                        │
       └──── events: scan-progress, scan-category, clean-progress,
                     scan-changed, navigate, theme-changed
```

Há duas janelas: a principal e um **painel da barra de menu** (`?window=panel`, classe `panel-window`), aberto a partir do ícone de bandeja (`tray.rs`) [O].

### Comandos IPC próprios (34) [O]

| Área | Comandos |
|---|---|
| Varredura | `scan_all_categories(daysThreshold, sizeThresholdMb, includeHidden, scanExternal)`, `cancel_category_scan`, `scan_large_files`, `scan_disk_usage`, `load_disk_usage` |
| Limpeza | `delete_paths(paths)` (o front manda lotes de 500), `empty_trash` |
| Apps | `scan_applications`, `quick_scan_applications`, `load_applications`, `uninstall_application(appPath, relatedPaths)`, `find_app_leftovers` |
| IA | `scan_ai_disk`, `get_ai_processes`, `ai_tools_running` |
| Sistema | `get_cpu_stats(topN)`, `get_memory_stats(topN)`, `get_gpu_stats`, `get_disk_info`, `get_primary_disk`, `get_battery_info`, `get_network_rates`, `get_os_info`, `get_mac_model`, `list_listening_ports`, `quit_app(name, force)`, `quit_pid` |
| Permissões | `check_full_disk_access`, `open_full_disk_access_settings` |
| Estado | `cache_read`, `cache_write`, `app_data_info`, `clear_app_data`, `ui_ready`, `fetch_banner(url, appName, version)` |

## 4. Como funciona a varredura

- **Smart Scan** (`scan_all_categories`): percorre categorias em paralelo e emite `scan-progress` (`files_seen`, `categories_done/total`) e, ao fim de cada uma, `scan-category` [O]. Cada resultado traz `total_size`, `file_count` e `safety_level` (`Safe` / `Review` / `Danger`) [O].
- **Categorias** encontradas nos strings [O]:
  - User Caches (`~/Library/Caches`), System Logs (`~/Library/Logs`)
  - Browser Caches: Chrome, Safari, Firefox, Brave, Arc, Edge
  - Package Manager Caches: `.npm`, `.pnpm-store`, `Library/Caches/Yarn`
  - Xcode Junk: DerivedData, Archives, iOS DeviceSupport
  - iOS Backups (`MobileSync/Backup`), Docker VM disk images ("review before cleaning")
  - Trash, Old Downloads (padrão de 90 dias), Large Files (padrão de 500 MB)
  - Duplicate Downloads ("confirmed by hash"; o hash provavelmente é BLAKE3 [I]), Mail attachments
- **Large Files**: usa o Spotlight (`mdfind -0 -onlyin <dir> "kMDItemFSSize > N"`) em vez de percorrer o disco [O nos strings; o uso exato é I].
- **Disk map**: `walkdir` com `rayon`, agregando `by_category`/`by_type` por extensão (media, documents, developer, caches…). O que não pôde ser lido entra em `unscanned_size`/`skipped` [O].
- **Pastas que ele evita ler**: `Library/Containers`, `Library/Mobile Documents`, `Library/CloudStorage`. Mensagens no app: "Cloud folder; reading it could start downloads" e "App sandbox data behind macOS privacy checks" [O].
- **Detecção de Full Disk Access**: tenta ler caminhos protegidos pelo TCC (`Library/Safari`, `Library/Cookies`, `com.apple.TCC`, `com.apple.sharedfilelist`) e abre `x-apple.systempreferences:…Privacy_AllFiles` [O nos strings; o mecanismo exato é I].
- Resultados ficam em cache (`scan-results.json`, `cache_read/write`), com reescaneamento a cada 30 min, 1 h, 6 h ou manual [O].

## 5. Como funciona a exclusão

- **Vai para o Lixo, não apaga direto**: `tell application "Finder" to delete POSIX file "…"` via `osascript`. As mensagens "Failed to move path to Trash" e "Moved to Trash but original could not be removed" indicam que, depois do Finder, ele confere se o original sumiu e tenta removê-lo [O nos strings; a ordem exata é I].
- **Travas no Rust** (mensagens de erro) [O]:
  - "Path is outside home directory"
  - "Cannot delete a whole home folder"
  - "Cannot delete non-app Applications path"
  - "Cannot delete system path", com lista que inclui `/sbin`, `/private/var`, `/private/etc`, `/Library/Apple`, `.Spotlight-V100`, `.fseventsd`, `/Volumes/…/.Trashes`
  - "Refusing to uninstall non-application path"
  - "<x> is a critical system process and can't be quit" (lista: `kernel_task`, `launchd`, `WindowServer`, `loginwindow`, `logind`, `configd`, `coreaudiod`, `Finder`, `SystemUIServer`…)
- `rm -rf` e `ditto` aparecem nos strings [O]. O uso provável é esvaziar o Lixo e copiar com fallback [I]. **[?] Sem decompilar não dá para confirmar quando o `rm -rf` roda.**
- **Desinstalar app**: remove o `.app` e os `relatedPaths` encontrados por `find_app_leftovers`, que usa a lista de apps já vistos para achar sobras [O].
- **Fechar app**: `tell application "X" to quit` e, com `force`, encerra por PID [O/I].

## 6. Módulo de IA (`ai_usage.rs`)

Mapeia o espaço em disco ocupado por ferramentas de IA e mostra quais estão rodando [O]:
- **Modelos**: Ollama (`OLLAMA_MODELS`, `~/.ollama/models`), LM Studio, Hugging Face (`HF_HOME`, hub e datasets), GPT4All, Jan, Whisper, PyTorch hub, DiffusionBee, Draw Things, Msty
- **Caches e dados de apps**: Claude (app + **Claude Code**: `~/.claude/shell-snapshots`, `cache`, `file-history`, `backups`, transcripts), ChatGPT, Atlas, Codex app e CLI (`~/.codex/sessions`…), Cursor, Windsurf/Codeium, Copilot, Gemini CLI, Antigravity, Perplexity
- **Processos**: ollama runner, llama-server, LM Studio, ComfyUI, Gradio/SD WebUI, vLLM, MCP servers, Claude Code (terminal ou app), Codex/Gemini CLI etc., além da GPU via `ioreg` (`PerformanceStatistics`, "Device Utilization %") [O]
- No plano grátis, apagar modelos ou dados de apps de IA **exige Pro** (`clean-ai`), com exceção de alguns tipos liberados (`Br`) [O]

> Atenção: "Claude Code session transcripts", "file-history" e "backups" estão na lista de itens limpáveis. Apagar isso apaga o histórico do Claude Code.

## 7. Monetização (Polar.sh)

- Compra única pela Polar: checkout em `buy.polar.sh/…` e portal em `polar.sh/zebki/portal` [O]
- **A licença é toda tratada no frontend (webview)**: `fetch` direto para `api.polar.sh/v1/customer-portal/license-keys/{activate,validate,deactivate}` com `organization_id` fixo. O resultado fica salvo em `localStorage["macprune-polar-license"]` [O]
- O label da ativação é um `machine-id` **aleatório** (`"Mac-" + Math.random()`) guardado em `localStorage`, não um identificador de hardware [O]
- A validação **libera em caso de falha**: com erro de rede, HTTP 429 ou 5xx, a licença continua válida [O]
- Limites do plano grátis [O]:
  - até 1 GB por limpeza
  - até 2 apps por desinstalação
  - fechar até 3 apps por dia (memória) e 5 por dia (CPU)
  - "selecionar todos" em Large Files é Pro
  - limpeza de IA é Pro

## 8. Rede

| Destino | Para quê |
|---|---|
| `macprune.com/api/v1/app/banner` | banner e promoções remotas (via Rust `fetch_banner`, envia `appName` e `version`) [O] |
| `api.polar.sh` | licença [O] |
| `mp.cdn.macprune.com/releases/update.json` | auto-update do Tauri, assinado com **minisign** (chave pública embutida, ID `3EA02477CFD83AA5`) [O] |
| `speed.cloudflare.com/__down`/`__up` | teste de velocidade da internet no painel (baixa cerca de 90 MB) [O] |
| `fonts.googleapis.com` | fontes [O] |

Não encontrei SDK de analytics ou telemetria (PostHog, Sentry, Mixpanel…) no bundle JS nem nos strings [O, busca limitada a esses nomes].

## 9. Outros

- Autostart (login item) via AppleScript `System Events` [O]
- O updater substitui o app com `do shell script "rm -rf … && mv -f …" with administrator privileges` quando precisa de permissão. É o comportamento padrão do plugin do Tauri [O]
- Monitor de sistema: CPU, memória, swap, GPU, bateria, rede, portas abertas (`lsof`), modelo do Mac (`hw.model`) [O]

## 10. Lacunas

- [?] A lógica exata do Rust (ordem Finder → `rm`, regras de idade por categoria, como `find_app_leftovers` monta os caminhos) exige decompilar. **O Ghidra não está instalado**, e o REA precisa de `GHIDRA_INSTALL_DIR` para isso.
- [?] O conteúdo atual do banner remoto e do `update.json` não foi baixado.
- [?] Nada foi observado em execução: todas as conclusões são estáticas.
