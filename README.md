<div align="center">

# 🎧 Zapret Discord YouTube Linux 📺

### Обход блокировок Discord и YouTube на Linux

Стратегии [Flowseal](https://github.com/Flowseal/zapret-discord-youtube) **2.0.0** · [nfqws2](https://github.com/bol-van/zapret2) **v1.0.8** от bol-van

Форк [Sergeydigl3/zapret-discord-youtube-linux](https://github.com/Sergeydigl3/zapret-discord-youtube-linux) с обновлёнными стратегиями и исправлениями

[![Release](https://img.shields.io/github/v/release/d1sold/zapret-discord-youtube-linux?style=for-the-badge)](https://github.com/d1sold/zapret-discord-youtube-linux/releases/latest)
[![Flowseal](https://img.shields.io/badge/Flowseal-2.0.0-blue?style=for-the-badge)](https://github.com/Flowseal/zapret-discord-youtube/releases/tag/2.0.0)
[![nfqws2](https://img.shields.io/badge/nfqws2-v1.0.8-blue?style=for-the-badge)](https://github.com/bol-van/zapret2/releases/tag/v1.0.8)

</div>

## Что изменено относительно оригинала

- Linux-ядро **nfqws2 v1.0.8** и все **24 стратегии Flowseal 2.0.0**, включая Lua, шаблоны, списки доменов и IP;
- четыре режима YouTube WS и отдельные диапазоны GameFilter для TCP и UDP;
- три встроенные пользовательские стратегии перенесены на Lua с прежними именами;
- при обновлении стратегий сохраняются только пользовательские `*-user.txt`: свежие списки из релиза больше не затираются старыми, режим ipset сохраняется;
- `quick_tune.sh` — быстрый перебор стратегий с проверкой Discord и YouTube (`sudo ./quick_tune.sh` или `sudo ./quick_tune.sh alt11 exp`);
- `diag.sh` — проверка, что правила nftables на месте и пакеты доходят до nfqws2.

> [!WARNING]
> **VPN в режиме TUN** (Throne, sing-box, Hiddify и т.п.): укажите в `conf.env` физический интерфейс (`interface=enp4s0`, `wlan0` и т.п.) вместо `any`. Иначе nfqws2 обрабатывает ещё и трафик TUN, очередь забивается, и обход отваливается через несколько секунд после запуска.

---

<div align="center">

[Быстрый старт](#быстрый-старт) • [Автообновление](#автообновление) • [Использование](#использование) • [Автозагрузка](#автозагрузка-системный-сервис) • [Поддержка](#поддержка-и-помощь)


</div>

## Быстрый старт

**Из git** (рекомендуется: работает автообновление адаптера через `git pull`):

```bash
git clone https://github.com/d1sold/zapret-discord-youtube-linux.git
cd zapret-discord-youtube-linux

./service.sh download-deps --default
./service.sh
```

**Или готовый архив** из [релизов](https://github.com/d1sold/zapret-discord-youtube-linux/releases/latest) (x86_64): стратегии и nfqws2 уже внутри, `download-deps` не нужен.

```bash
tar xzf zapret-discord-youtube-linux-*-x86_64.tar.gz
cd zapret-discord-youtube-linux
./service.sh
```

Скрипт интерактивно предложит выбрать действие: запуск, управление сервисом, настройку конфигурации и т.д.

Подобрать рабочую стратегию: `sudo ./quick_tune.sh` (см. [подбор стратегий](#автоматический-подбор-стратегий)).

> `./service.sh setup-permissions` настраивает NOPASSWD для файрвола. Для ручного запуска nfqws2 используются sudo или doas. В пользовательской установке nfqws2 сбрасывает права до владельца каталога проекта и может читать списки в закрытом домашнем каталоге.

> 💡 Что-то не работает? Сначала прочитайте раздел [Поддержка и помощь](#поддержка-и-помощь)

---

**Требования:**
- **nftables** (по умолчанию) или **iptables**: выбирается автоматически, можно задать явно (`firewall_backend=` в `conf.env` или `-fb`)
- `curl`, `git`
- Поддерживаемые архитектуры: **x86_64, ARM, MIPS и др.** (автоматическое определение; готовый архив в релизах — только x86_64)

---

## О версиях

Адаптер по умолчанию использует:
- **nfqws2**: v1.0.8 (рекомендованная версия, прописана в `src/lib/constants.sh` как `ZAPRET_RECOMMENDED_VERSION`)
- **Стратегии**: Flowseal [2.0.0](https://github.com/Flowseal/zapret-discord-youtube/releases/tag/2.0.0) (прописан в `src/lib/constants.sh` как `MAIN_REPO_REV`)

Вы можете изменить версии:
- Интерактивно: `./service.sh download-deps` (выбор из доступных версий)
- Напрямую: `./service.sh download-deps -z v1.0.8 -s 2.0.0`
- В коде: отредактируйте константы в `src/lib/constants.sh`

Если текущая версия не работает, попробуйте [релизы](https://github.com/d1sold/zapret-discord-youtube-linux/releases).

## Автообновление

```bash
./service.sh update --check     # есть ли новые версии
sudo ./service.sh update        # обновить сейчас
./service.sh update --enable-timer   # проверять раз в сутки (systemd)
./service.sh update --status    # статус таймера и последние записи лога
```

`update` обновляет сам адаптер (`git pull`), стратегии Flowseal и nfqws2 до последних версий и проверяет результат:

1. все стратегии прогоняются через `nfqws2 --dry-run`;
2. после перезапуска сервиса проверяется, что открывается всё, что открывалось до обновления (Discord, его CDN, YouTube): сразу и повторно через 30 секунд;
3. если текущая стратегия перестала работать, автоматически подбирается другая;
4. если не работает ни одна, всё откатывается к предыдущей версии.

При переходе с 1.10.4 сохраняются `conf.env`, пользовательские списки и старый бинарник `nfqws`. Обновление сначала загружает `nfqws2` рядом со старым бинарником. При откате адаптер использует ядро, соответствующее восстановленной стратегии. Собственные стратегии с `--dpi-desync` нужно перенести на Lua для работы со списками Flowseal 2.

Лог пишется в `update.log`. Локальные правки кода адаптера не затираются. При них `git pull` пропускается.

Новые версии Flowseal и nfqws2 также раз в сутки проверяет GitHub Actions: при выходе новой версии автоматически публикуется [релиз](https://github.com/d1sold/zapret-discord-youtube-linux/releases) с готовым архивом.

**Сторонние проекты:**
- [Версия от Snowy-Fluffy](https://github.com/Snowy-Fluffy/zapret.installer)

---

# Использование

## Интерактивный режим

```bash
./service.sh
```

Меню предлагает:
1. **Запустить** — интерактивный выбор интерфейса, gamefilter и стратегии, запуск в текущем терминале
2. **Управление сервисом** — установка/удаление/перезапуск системного сервиса
3. **Изменить конфигурацию** — редактирование `conf.env`
4. **Управление зависимостями** — загрузка nfqws2 и стратегий
5. **Ярлык в меню приложений**
6. **Права доступа** — NOPASSWD для файрвола
7. **Режим ipset** — переключение `Loaded` (список IP из `ipset-all.txt`) → `Any` (весь трафик на портах стратегии) → `None` (только списки доменов)

## Конфигурация (conf.env)

Создаётся интерактивно (`./service.sh config edit`) или вручную:

```bash
strategy=general_alt11.bat
interface=any
gamefiltertcp=false
gamefilterudp=false
firewall_backend=auto
youtube_ws=ws-disorder
```

| Параметр | Значение |
|---|---|
| `strategy` | имя файла стратегии (`./service.sh strategy list`) |
| `interface` | сетевой интерфейс или `any`. При VPN в режиме TUN — только физический (`enp4s0`, `wlan0`) |
| `gamefiltertcp` / `gamefilterudp` | включают GameFilter отдельно для TCP и UDP (`true`/`false`) |
| `gamefiltertcp_ports` / `gamefilterudp_ports` | порты и диапазоны через запятую, например `3074,27015-27030`. По умолчанию `1024-65535` |
| `youtube_ws` | `ws-disorder` (по умолчанию), `ws-disorder2`, `ws-fake` или `disabled`. Режим применяется к `googlevideo.com` |
| `firewall_backend` | `auto`, `nftables` или `iptables` (необязательно, по умолчанию `auto`) |

## Управление через CLI

### Основные команды

```bash
./service.sh --help  # показать справку по командам
```

### Управление зависимостями

```bash
# Скачать nfqws2 и стратегии (интерактивный выбор версий)
./service.sh download-deps

# Скачать рекомендованные версии (неинтерактивно)
./service.sh download-deps --default

# Скачать конкретные версии (тег nfqws2 и тег/коммит стратегий Flowseal)
./service.sh download-deps -z v1.0.8 -s 2.0.0

# Показать доступные стратегии
./service.sh strategy list

# Проверить параметры и файлы стратегии без запуска сервиса
./service.sh strategy check general_alt14.bat
```

### Запуск zapret

```bash
# Интерактивный режим (запрос параметров)
./service.sh run

# Загрузка из конфигурационного файла
./service.sh run --config conf.env

# Прямые параметры
./service.sh run -s general.bat -i enp0s3
./service.sh run -s general.bat -i enp0s3 -gt -gu  # с gamefiltertcp и gamefilterudp
./service.sh run -s general.bat -fb iptables      # через iptables
```

### Управление системным сервисом

```bash
# Интерактивное меню управления сервисом
./service.sh service

# Установить и запустить сервис
./service.sh service install

# Показать статус
./service.sh service status

# Запустить/остановить/перезапустить
./service.sh service start
./service.sh service stop
./service.sh service restart

# Удалить сервис
./service.sh service remove
```

### Управление конфигурацией

```bash
# Показать текущую конфигурацию
./service.sh config show

# Интерактивное редактирование
./service.sh config edit

# Установить конфигурацию напрямую
./service.sh config set general.bat
./service.sh config set general.bat enp0s3 -gt -gu  # с gamefiltertcp и gamefilterudp
./service.sh config set alt11 -n                    # короткое имя (general_alt11.bat), без перезапуска сервиса
./service.sh config set general.bat -fb iptables    # бэкенд файрвола
```

### Создание ярлыка в меню приложений

```bash
# Создать ярлык в меню приложений (для GUI запуска)
./service.sh desktop install

# Удалить ярлык из меню приложений
./service.sh desktop remove
```

После установки ярлыка вы сможете запустить zapret из меню приложений вашей системы (категория "Сеть" или "Система").

### Утилиты

```bash
# Остановить nfqws2 и очистить правила файрвола
./service.sh kill

# Диагностика: правила на месте? доходят ли пакеты до nfqws2? (результат в diag_result.txt)
sudo ./diag.sh
```

---

## Автоматический подбор стратегий

```bash
sudo ./quick_tune.sh               # все стратегии
sudo ./quick_tune.sh alt11 exp     # только указанные
```

Быстрый неинтерактивный перебор: каждая стратегия запускается на несколько секунд, проверяются discord.com, gateway, CDN и media Discord, youtube.com и ytimg. Результат — таблица в терминале и в `quick_tune_results.txt`. Сервис на время проверки останавливается и потом запускается снова. Интерфейс и режим YouTube WS берутся из `conf.env`. Сетевые пробы идут напрямую, игнорируя прокси из переменных окружения.

-----
```bash
./auto_tune_youtube.sh
```

Скрипт автоматически:
1. Перебирает все стратегии из `custom-strategies/` и `zapret-latest/`
2. Тестирует доступ к YouTube
3. Сохраняет результаты в `auto_tune_youtube_results.txt`
4. Предлагает запустить или сохранить рабочую стратегию в `conf.env`

> Функционал экспериментальный, достоверность не гарантирована

-----
```bash
./auto_tune.sh
```

Скрипт для проверки любого домена:
1. Перебирает все стратегии из `custom-strategies/` и `zapret-latest/`
2. Тестирует доступ ко всем указанным через пробел доменам
3. Сохраняет стратегии, сработавшие на все указанные домены, в `auto_tune_results.txt`

> Функционал также экспериментальный


---

## Автозагрузка (системный сервис)

```bash
# Через CLI
./service.sh service install

# Или через интерактивное меню
./service.sh
# -> выбрать "2. Управление сервисом" -> "1. Установить и запустить сервис"
```

Скрипт:
- Проверяет `conf.env` (если пустой — запросит параметры интерактивно)
- Создаёт сервис для автозапуска (поддерживает systemd, OpenRC, runit, s6, dinit)
- Использует значения из `conf.env`

<details>
<summary>Для systemd систем</summary>

Просмотреть статус сервиса можно командой:

```bash
systemctl status zapret_discord_youtube.service
```

Посмотреть логи сервиса:

```bash
journalctl -u zapret_discord_youtube.service
```

</details>

<details>
<summary>Для OpenRC систем</summary>

Просмотреть статус сервиса можно командой:

```bash
rc-service zapret_discord_youtube status
```

Посмотреть логи сервиса:

```bash
rc-service zapret_discord_youtube logs
```

</details>

<details>
<summary>Для runit систем</summary>

Просмотреть статус сервиса можно командой:

```bash
sv status zapret_discord_youtube
```

Посмотреть логи сервиса:

```bash
tail -f /var/log/zapret_discord_youtube/current
```

</details>

<details>
<summary>Для s6 систем</summary>

Просмотреть статус сервиса можно командой:

```bash
s6-svstat /var/service/zapret_discord_youtube
```

Посмотреть логи сервиса:

```bash
tail -f /var/log/zapret_discord_youtube/current
```

</details>

<details>
<summary>Для dinit систем</summary>

Просмотреть статус сервиса можно командой:

```bash
dinitctl status zapret_discord_youtube
```

Посмотреть логи сервиса:

```bash
dinitctl log zapret_discord_youtube
```

</details>

---

## Поддержка и помощь

> [!IMPORTANT]
> Это АДАПТЕР! Не гарантирует, что стратегии разблокируют всё.

### Если ничего не работает

**Прежде чем создавать Issue или Discussion:**

1. Посмотрите [Issues в репозитории со стратегиями](https://github.com/Flowseal/zapret-discord-youtube/issues) — возможно, проблема уже обсуждается там
2. Попробуйте другие стратегии или воспользуйтесь [автоматическим подбором](#автоматический-подбор-стратегий)
3. Проверьте [Discussions](https://github.com/Flowseal/zapret-discord-youtube/discussions) — там обсуждают рабочие решения

### Когда создавать Issue здесь

**Когда писать в [Issues](https://github.com/d1sold/zapret-discord-youtube-linux/issues):**
- Ошибки в работе **скрипта адаптера**
- Вопросы по работе **скрипта адаптера**
- Предложение добавить стратегию в custom-strategies

**Поиск рабочих стратегий и обмен опытом** — в [Discussions Flowseal](https://github.com/Flowseal/zapret-discord-youtube/discussions).

**Pull Request приветствуются.**

---

## Авторы и благодарности

- **[Sergeydigl3](https://github.com/Sergeydigl3)** — автор оригинального Linux-адаптера [zapret-discord-youtube-linux](https://github.com/Sergeydigl3/zapret-discord-youtube-linux), на котором основан этот форк. Поддержать автора оригинала:

  [![Telegram Channel](https://img.shields.io/badge/Telegram-Канал-2CA5E0?style=flat&logo=telegram&logoColor=white)](https://t.me/+oOPnF-TKMAIxMjg6)
  [![Telegram Chat](https://img.shields.io/badge/Telegram-Чат-2CA5E0?style=flat&logo=telegram&logoColor=white)](https://t.me/+mPohxYQQdZoyMjRi)
  [![Boosty](https://img.shields.io/badge/Boosty-Сказать_спасибо-FF6154?style=flat&logo=data:image/svg+xml;base64,PHN2ZyB3aWR0aD0iMjQiIGhlaWdodD0iMjQiIHZpZXdCb3g9IjAgMCAyNCAyNCIgZmlsbD0ibm9uZSIgeG1sbnM9Imh0dHA6Ly93d3cudzMub3JnLzIwMDAvc3ZnIj4KPHBhdGggZD0iTTEyIDI0QzE4LjYyNzQgMjQgMjQgMTguNjI3NCAyNCAxMkMyNCA1LjM3MjU4IDE4LjYyNzQgMCAxMiAwQzUuMzcyNTggMCAwIDUuMzcyNTggMCAxMkMwIDE4LjYyNzQgNS4zNzI1OCAyNCAxMiAyNFoiIGZpbGw9IndoaXRlIi8+Cjwvc3ZnPgo=&logoColor=white)](https://boosty.to/sergeydigl3/about)

  Контрибьюторы оригинала:

  <a href="https://github.com/Sergeydigl3/zapret-discord-youtube-linux/graphs/contributors"><img src="https://contrib.rocks/image?repo=Sergeydigl3/zapret-discord-youtube-linux" alt="Contributors" /></a>

- **[Flowseal](https://github.com/Flowseal/zapret-discord-youtube)** — стратегии обхода.
- **[bol-van](https://github.com/bol-van/zapret2)** — zapret / nfqws2 (MIT).
