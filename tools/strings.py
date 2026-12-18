#!/usr/bin/env python3
"""Translations for the app UI. Keys are the English strings used in the Swift sources.
Writes Resources/Localizations/<lang>.lproj/Localizable.strings for zh-Hans, ja, ko
(and an en.lproj so macOS lists English as a supported language).

    python3 tools/strings.py && python3 tools/extract-strings.py --check
"""
import os

# key: (zh-Hans, ja, ko)
T = {
    # Tabs, sidebar, sections
    "Monitor": ("监控", "モニター", "모니터"),
    "Overview": ("总览", "概要", "개요"),
    "Agents": ("代理", "エージェント", "에이전트"),
    "File Locks": ("文件锁", "ファイルロック", "파일 잠금"),
    "File locks": ("文件锁", "ファイルロック", "파일 잠금"),
    "Activity": ("活动", "アクティビティ", "활동"),
    "Rewind": ("回退", "巻き戻し", "되돌리기"),
    "Integrations": ("接入", "連携", "연동"),
    "Setup": ("设置", "セットアップ", "설정"),
    "Airbag": ("气囊", "エアバッグ", "에어백"),

    # Status
    "Armed": ("已就绪", "作動準備完了", "준비됨"),
    "Queuing Conflict": ("冲突排队中", "競合を順番待ち", "충돌 대기 중"),
    "Airbag Deployed": ("气囊已弹出", "エアバッグ作動", "에어백 작동"),
    "Keeping Mac awake": ("保持 Mac 唤醒", "Mac をスリープさせない", "Mac 깨어 있음 유지"),
    "Sleep allowed": ("允许休眠", "スリープ可", "잠자기 허용"),
    "Keep Awake: On": ("保持唤醒：开", "スリープ防止：オン", "깨어 있음: 켬"),
    "Keep Awake: Off": ("保持唤醒：关", "スリープ防止：オフ", "깨어 있음: 끔"),
    "Auto keep-awake": ("自动保持唤醒", "自動でスリープ防止", "자동 깨어 있음"),
    "Prevents idle sleep while at least one AI agent is running":
        ("至少有一个 AI 代理在运行时，阻止 Mac 闲置休眠", "AI エージェントが 1 つでも動いている間はスリープしません",
         "AI 에이전트가 하나라도 실행 중이면 유휴 잠자기를 막습니다"),
    "starting…": ("启动中…", "起動中…", "시작 중…"),
    "starting": ("启动中", "起動中", "시작 중"),
    "Starting server…": ("正在启动服务器…", "サーバーを起動中…", "서버 시작 중…"),
    "server offline": ("服务器离线", "サーバー停止中", "서버 오프라인"),
    "offline": ("离线", "停止中", "오프라인"),
    "listening": ("监听中", "待機中", "수신 대기 중"),
    "127.0.0.1:%@ · listening": ("127.0.0.1:%@ · 监听中", "127.0.0.1:%@ · 待機中", "127.0.0.1:%@ · 수신 대기 중"),
    "curl copied": ("已复制 curl 命令", "curl をコピーしました", "curl 복사됨"),
    "v%@ · 100%% local · no telemetry": ("v%@ · 100%% 本地 · 无数据上报", "v%@ · 100%% ローカル · テレメトリなし", "v%@ · 100%% 로컬 · 원격 측정 없음"),
    "Concurrency airbag for vibe coding": ("给 vibe coding 的并发气囊", "バイブコーディングのための同時編集エアバッグ", "바이브 코딩을 위한 동시 편집 에어백"),
    "Open VibeAirbag": ("打开 VibeAirbag", "VibeAirbag を開く", "VibeAirbag 열기"),
    "Open the VibeAirbag window": ("打开 VibeAirbag 窗口", "VibeAirbag のウインドウを開く", "VibeAirbag 창 열기"),
    "Quit": ("退出", "終了", "종료"),

    # Banner / overview text
    "%@. Every edit is blocked until you reset.": ("%@。在你重置之前，所有修改都会被拦下。", "%@。リセットするまで、すべての編集を止めています。", "%@. 재설정할 때까지 모든 편집이 막힙니다."),
    "Edit loop detected": ("检测到修改死循环", "編集ループを検出", "편집 루프 감지"),
    "another agent": ("另一个代理", "別のエージェント", "다른 에이전트"),
    "%@ is waiting for %@ to finish %@.": ("%@ 正在等 %@ 改完 %@。", "%@ は %@ が %@ を書き終えるのを待っています。", "%@이(가) %@의 %@ 작업이 끝나기를 기다리는 중입니다."),
    "An agent is waiting for a file.": ("有一个代理在等文件。", "エージェントがファイルを待っています。", "에이전트가 파일을 기다리는 중입니다."),
    "File locks, APFS snapshots and the loop breaker are on. Agents take turns on each file.":
        ("文件锁、APFS 快照和死循环熔断已开启。每个文件都由代理轮流修改。",
         "ファイルロック、APFS スナップショット、ループ遮断が有効です。エージェントはファイルごとに順番に編集します。",
         "파일 잠금, APFS 스냅숏, 루프 차단이 켜져 있습니다. 에이전트는 파일마다 차례대로 편집합니다."),
    "File locks, APFS snapshots and the loop breaker are on. It trips when edits keep undoing each other.":
        ("文件锁、APFS 快照和死循环熔断已开启。修改反复互相撤销时就会触发。",
         "ファイルロック、APFS スナップショット、ループ遮断が有効です。編集が互いに打ち消し合い続けると作動します。",
         "파일 잠금, APFS 스냅숏, 루프 차단이 켜져 있습니다. 편집이 서로를 계속 되돌리면 작동합니다."),
    "Agents running": ("运行中的代理", "実行中のエージェント", "실행 중인 에이전트"),
    "Files locked": ("已锁定文件", "ロック中のファイル", "잠긴 파일"),
    "Conflicts blocked": ("已拦截冲突", "防いだ競合", "막은 충돌"),
    "Snapshots": ("快照", "スナップショット", "스냅숏"),
    "conflicts blocked": ("已拦截冲突", "防いだ競合", "막은 충돌"),
    "locks held": ("持有的锁", "保持中のロック", "보유 중인 잠금"),
    "snapshots": ("快照", "スナップショット", "스냅숏"),
    "Show All": ("全部显示", "すべて表示", "모두 보기"),
    "Manage": ("管理", "管理", "관리"),
    "Recent Activity": ("最近活动", "最近のアクティビティ", "최근 활동"),
    "Protected Tools": ("已保护的工具", "保護中のツール", "보호 중인 도구"),
    "Enforced": ("强制生效", "強制", "강제 적용"),
    "Advisory": ("提示型", "任意", "권고"),
    "No agent is connected yet. Switch on the tools you use in Integrations.":
        ("还没有接入任何代理。在“接入”里打开你在用的工具。", "まだエージェントが接続されていません。「連携」で使っているツールをオンにしてください。",
         "아직 연결된 에이전트가 없습니다. '연동'에서 쓰는 도구를 켜세요."),
    "Nothing yet": ("暂无", "まだありません", "아직 없음"),
    "No AI agents running": ("没有正在运行的 AI 代理", "実行中の AI エージェントはありません", "실행 중인 AI 에이전트 없음"),
    "No AI agents running. Start Claude Code, Qwen Code, Codex, Gemini CLI…":
        ("没有正在运行的 AI 代理。启动 Claude Code、Qwen Code、Codex、Gemini CLI…", "実行中の AI エージェントはありません。Claude Code、Qwen Code、Codex、Gemini CLI などを起動してください…",
         "실행 중인 AI 에이전트가 없습니다. Claude Code, Qwen Code, Codex, Gemini CLI 등을 시작하세요…"),
    "No AI agents running. Start Claude Code, Qwen Code, Codex, Gemini CLI, OpenCode…":
        ("没有正在运行的 AI 代理。启动 Claude Code、Qwen Code、Codex、Gemini CLI、OpenCode…", "実行中の AI エージェントはありません。Claude Code、Qwen Code、Codex、Gemini CLI、OpenCode などを起動してください…",
         "실행 중인 AI 에이전트가 없습니다. Claude Code, Qwen Code, Codex, Gemini CLI, OpenCode 등을 시작하세요…"),
    "Active agents": ("运行中的代理", "実行中のエージェント", "실행 중인 에이전트"),
    "LIVE ACTIVITY": ("实时活动", "ライブアクティビティ", "실시간 활동"),
    "$ waiting for agents…": ("$ 等待代理…", "$ エージェントを待っています…", "$ 에이전트 대기 중…"),
    "Copy log": ("复制日志", "ログをコピー", "로그 복사"),
    "Copy Log": ("复制日志", "ログをコピー", "로그 복사"),
    "Copied": ("已复制", "コピーしました", "복사됨"),
    "Copied!": ("已复制！", "コピーしました", "복사됨!"),
    "%@ held · %@ waiting": ("%@ 个占用 · %@ 个排队", "保持 %@ · 待機 %@", "보유 %@ · 대기 %@"),

    # Agents
    "Agent": ("代理", "エージェント", "에이전트"),
    "Project": ("项目", "プロジェクト", "프로젝트"),
    "Branch": ("分支", "ブランチ", "브랜치"),
    "PID": ("PID", "PID", "PID"),
    "Uptime": ("运行时长", "稼働時間", "실행 시간"),
    "State": ("状态", "状態", "상태"),
    "Paused": ("已暂停", "一時停止中", "일시 정지됨"),
    "Running": ("运行中", "実行中", "실행 중"),
    "paused": ("已暂停", "一時停止", "일시 정지"),
    "running": ("运行中", "実行中", "실행 중"),
    "Pause": ("暂停", "一時停止", "일시 정지"),
    "Resume": ("继续", "再開", "재개"),
    "Resume (SIGCONT)": ("继续（SIGCONT）", "再開（SIGCONT）", "재개 (SIGCONT)"),
    "Pause with all child processes (SIGSTOP)": ("连同子进程一起暂停（SIGSTOP）", "子プロセスごと一時停止（SIGSTOP）", "하위 프로세스와 함께 일시 정지 (SIGSTOP)"),
    "Pause (SIGSTOP), with all its child processes": ("连同子进程一起暂停（SIGSTOP）", "子プロセスごと一時停止（SIGSTOP）", "하위 프로세스와 함께 일시 정지 (SIGSTOP)"),
    "Kill with all child processes (SIGKILL)": ("连同子进程一起结束（SIGKILL）", "子プロセスごと強制終了（SIGKILL）", "하위 프로세스와 함께 강제 종료 (SIGKILL)"),
    "Kill (SIGKILL). Click twice.": ("结束（SIGKILL）。需点两次。", "強制終了（SIGKILL）。2 回クリック。", "강제 종료 (SIGKILL). 두 번 클릭하세요."),
    "Kill": ("结束", "強制終了", "강제 종료"),
    "Kill…": ("结束…", "強制終了…", "강제 종료…"),
    "Kill?": ("结束？", "終了？", "종료?"),
    "Kill %@?": ("结束 %@？", "%@ を強制終了しますか？", "%@을(를) 강제 종료할까요?"),
    "agent": ("代理", "エージェント", "에이전트"),
    "PID %@ and all its child processes get SIGKILL. Unsaved work in that session is lost.":
        ("PID %@ 及其所有子进程会收到 SIGKILL。该会话中未保存的内容会丢失。", "PID %@ とそのすべての子プロセスに SIGKILL を送ります。そのセッションの未保存の作業は失われます。",
         "PID %@와(과) 모든 하위 프로세스에 SIGKILL을 보냅니다. 그 세션에서 저장하지 않은 작업은 사라집니다."),
    "Show Project in Finder": ("在访达中显示项目", "プロジェクトを Finder で表示", "Finder에서 프로젝트 보기"),
    "pid %@ · up %@": ("pid %@ · 已运行 %@", "pid %@ · 稼働 %@", "pid %@ · 실행 %@"),
    "pid %@": ("pid %@", "pid %@", "pid %@"),

    # Locks
    "Held": ("占用中", "保持中", "보유 중"),
    "Waiting": ("排队中", "待機中", "대기 중"),
    "File": ("文件", "ファイル", "파일"),
    "Folder": ("文件夹", "フォルダ", "폴더"),
    "Held by": ("占用者", "保持しているエージェント", "보유자"),
    "Auto-release": ("自动释放", "自動解除", "자동 해제"),
    "Waiting for": ("等待的文件", "待っているファイル", "기다리는 파일"),
    "Holder": ("占用者", "保持者", "보유자"),
    "Waited": ("已等待", "待ち時間", "대기 시간"),
    "No files locked": ("没有被锁定的文件", "ロック中のファイルはありません", "잠긴 파일 없음"),
    "No agent is waiting": ("没有代理在排队", "待っているエージェントはいません", "대기 중인 에이전트 없음"),
    "Locks release themselves after %@ s.": ("锁会在 %@ 秒后自动释放。", "ロックは %@ 秒で自動解除されます。", "잠금은 %@초 뒤 자동으로 풀립니다."),
    "1 conflict blocked since launch.": ("启动以来已拦截 1 次冲突。", "起動以来 1 件の競合を防ぎました。", "시작 이후 충돌 1건을 막았습니다."),
    "%@ conflicts blocked since launch.": ("启动以来已拦截 %@ 次冲突。", "起動以来 %@ 件の競合を防ぎました。", "시작 이후 충돌 %@건을 막았습니다."),
    "auto-release %@ s": ("%@ 秒后自动释放", "%@ 秒で自動解除", "%@초 뒤 자동 해제"),
    "waiting for %@": ("等待 %@", "%@ を待機中", "%@ 대기 중"),
    "held by %@": ("被 %@ 占用", "%@ が保持中", "%@이(가) 보유 중"),
    "not released in %@ s": ("%@ 秒内未释放", "%@ 秒以内に解除されませんでした", "%@초 안에 해제되지 않음"),

    # Activity
    "Time": ("时间", "時刻", "시간"),
    "Event": ("事件", "イベント", "이벤트"),
    "Detail": ("详情", "詳細", "세부 정보"),
    "Filter events": ("筛选事件", "イベントを絞り込む", "이벤트 필터"),
    "No activity yet": ("还没有活动", "まだアクティビティはありません", "아직 활동 없음"),
    "Copy the whole log as plain text": ("把完整日志复制为纯文本", "ログ全体をテキストとしてコピー", "전체 로그를 텍스트로 복사"),
    "you": ("你", "あなた", "나"),
    "airbag re-armed": ("气囊已重新就绪", "エアバッグを再設定", "에어백 재설정됨"),
    "APFS clone": ("APFS 克隆", "APFS クローン", "APFS 복제"),
    "copy": ("拷贝", "コピー", "복사본"),
    "to the version before %@": ("回到 %@ 修改之前的版本", "%@ の編集前の版へ", "%@ 편집 전 버전으로"),

    # Rewind
    "Before edit by": ("修改前（修改者）", "編集前（編集者）", "편집 전 (편집자)"),
    "Taken": ("快照时间", "作成日時", "생성 시각"),
    "Restored": ("已恢复", "復元しました", "복원됨"),
    "Failed": ("失败", "失敗", "실패"),
    "Rewind %@…": ("回退 %@…", "%@ を巻き戻す…", "%@ 되돌리기…"),
    "Rewind %@?": ("回退 %@？", "%@ を巻き戻しますか？", "%@을(를) 되돌릴까요?"),
    "Rewind failed": ("回退失败", "巻き戻しに失敗しました", "되돌리기 실패"),
    "The file goes back to the version from before %@ edited it. The current version is snapshotted first, so this can be undone.":
        ("文件会回到 %@ 修改之前的版本。当前版本会先存一份快照，所以这一步可以撤销。", "ファイルは %@ が編集する前の版に戻ります。現在の版を先にスナップショットするので、元に戻せます。",
         "파일이 %@이(가) 편집하기 전 버전으로 돌아갑니다. 현재 버전은 먼저 스냅숏으로 남기므로 취소할 수 있습니다."),
    "the agent": ("代理", "エージェント", "에이전트"),
    "Show Snapshot in Finder": ("在访达中显示快照", "スナップショットを Finder で表示", "Finder에서 스냅숏 보기"),
    "Show Original in Finder": ("在访达中显示原文件", "元のファイルを Finder で表示", "Finder에서 원본 보기"),
    "Snapshots Folder": ("快照文件夹", "スナップショットフォルダ", "스냅숏 폴더"),
    "Open Snapshots Folder": ("打开快照文件夹", "スナップショットフォルダを開く", "스냅숏 폴더 열기"),
    "Open the snapshots folder in Finder": ("在访达中打开快照文件夹", "スナップショットフォルダを Finder で開く", "Finder에서 스냅숏 폴더 열기"),
    "No snapshots yet. One is taken each time an agent locks an existing file.":
        ("还没有快照。代理每次锁定已有文件时都会自动拍一张。", "まだスナップショットはありません。エージェントが既存のファイルをロックするたびに作成されます。",
         "아직 스냅숏이 없습니다. 에이전트가 기존 파일을 잠글 때마다 만들어집니다."),
    "No snapshots yet. One is taken automatically, using an APFS clone, each time an agent locks an existing file.":
        ("还没有快照。代理每次锁定已有文件时，都会用 APFS 克隆自动拍一张。", "まだスナップショットはありません。エージェントが既存のファイルをロックするたびに、APFS クローンで自動的に作成されます。",
         "아직 스냅숏이 없습니다. 에이전트가 기존 파일을 잠글 때마다 APFS 복제로 자동으로 만들어집니다."),
    "Recent APFS snapshots": ("最近的 APFS 快照", "最近の APFS スナップショット", "최근 APFS 스냅숏"),
    "last 10": ("最近 10 个", "直近 10 件", "최근 10개"),
    "Restore this version to %@. The current version is snapshotted first.":
        ("把这个版本恢复到 %@。会先给当前版本拍一张快照。", "この版を %@ に復元します。現在の版は先にスナップショットされます。",
         "이 버전을 %@에 복원합니다. 현재 버전은 먼저 스냅숏으로 남깁니다."),

    # Integrations
    "Advisory (MCP)": ("提示型（MCP）", "任意（MCP）", "권고 (MCP)"),
    "Hooks run before every edit. A busy file or a deployed airbag blocks the edit and tells the agent why.":
        ("钩子在每次修改前运行。文件被占用或气囊已弹出时，会拦下这次修改并告诉代理原因。", "フックはすべての編集の前に実行されます。ファイルが使用中、またはエアバッグ作動中なら編集を止め、理由をエージェントに伝えます。",
         "훅은 모든 편집 전에 실행됩니다. 파일이 사용 중이거나 에어백이 작동 중이면 편집을 막고 에이전트에게 이유를 알려 줍니다."),
    "These agents get acquire_file_lock and release_file_lock tools. They only help when the model calls them, so add the Safety Prompt to the agent's rules.":
        ("这些代理会得到 acquire_file_lock 和 release_file_lock 工具。只有模型主动调用时才起作用，所以请把安全提示词加进代理的规则。",
         "これらのエージェントには acquire_file_lock と release_file_lock ツールが追加されます。モデルが呼び出したときだけ効くので、Safety Prompt をエージェントのルールに加えてください。",
         "이 에이전트들은 acquire_file_lock과 release_file_lock 도구를 받습니다. 모델이 호출할 때만 효과가 있으니 Safety Prompt를 에이전트 규칙에 추가하세요."),
    "Safety Prompt": ("安全提示词", "Safety Prompt", "Safety Prompt"),
    "Copy Safety Prompt": ("复制安全提示词", "Safety Prompt をコピー", "Safety Prompt 복사"),
    "Copy Global Safety Prompt": ("复制全局安全提示词", "Safety Prompt をコピー", "Safety Prompt 복사"),
    "Last backup": ("最近备份", "最新のバックアップ", "최근 백업"),
    "Not installed": ("未安装", "未インストール", "설치되지 않음"),
    "not detected": ("未检测到", "未検出", "감지 안 됨"),
    "enforced": ("强制", "強制", "강제"),
    "advisory": ("提示", "任意", "권고"),
    "PreToolUse / PostToolUse hooks": ("PreToolUse / PostToolUse 钩子", "PreToolUse / PostToolUse フック", "PreToolUse / PostToolUse 훅"),
    "MCP server (config.toml)": ("MCP 服务（config.toml）", "MCP サーバー（config.toml）", "MCP 서버 (config.toml)"),
    "MCP server": ("MCP 服务", "MCP サーバー", "MCP 서버"),
    "%@ is not plain JSON (comments?). Left untouched.": ("%@ 不是纯 JSON（含注释？），没有改动。", "%@ は純粋な JSON ではありません（コメント？）。変更していません。", "%@은(는) 순수 JSON이 아닙니다(주석?). 그대로 두었습니다."),
    "Hooks run before every edit; a busy file or a deployed airbag blocks the edit.":
        ("钩子在每次修改前运行；文件被占用或气囊已弹出时会拦下修改。", "フックはすべての編集の前に実行され、ファイルが使用中かエアバッグ作動中なら編集を止めます。",
         "훅은 모든 편집 전에 실행되며, 파일이 사용 중이거나 에어백이 작동 중이면 편집을 막습니다."),
    "MCP tools: protection works when the model calls acquire_file_lock. Add the Safety Prompt to its rules.":
        ("MCP 工具：模型调用 acquire_file_lock 时才有保护。请把安全提示词加进它的规则。", "MCP ツール：モデルが acquire_file_lock を呼んだときに保護が効きます。Safety Prompt をルールに加えてください。",
         "MCP 도구: 모델이 acquire_file_lock을 호출할 때 보호됩니다. Safety Prompt를 규칙에 추가하세요."),
    "One-click integrations": ("一键接入", "ワンクリック連携", "원클릭 연동"),
    "Local lock server": ("本地锁服务", "ローカルのロックサーバー", "로컬 잠금 서버"),
    "Other agents": ("其他代理", "その他のエージェント", "기타 에이전트"),
    "Paste this into any agent's rules (AGENTS.md, CLAUDE.md, GEMINI.md, .cursorrules) so it locks before every edit.":
        ("把它贴进任意代理的规则文件（AGENTS.md、CLAUDE.md、GEMINI.md、.cursorrules），让它每次修改前先加锁。",
         "エージェントのルール（AGENTS.md、CLAUDE.md、GEMINI.md、.cursorrules）に貼り付けると、毎回の編集前にロックを取るようになります。",
         "에이전트 규칙(AGENTS.md, CLAUDE.md, GEMINI.md, .cursorrules)에 붙여 넣으면 편집할 때마다 먼저 잠급니다."),
    "Backup saved: %@": ("已备份：%@", "バックアップを保存しました：%@", "백업 저장됨: %@"),
    "49152 is taken by another process (often macOS's rapportd), so %@ is used. Hooks and the MCP server find it automatically.":
        ("49152 端口被其他进程占用（通常是 macOS 的 rapportd），所以改用 %@。钩子和 MCP 服务会自动找到它。",
         "49152 は別のプロセス（多くは macOS の rapportd）が使っているため、%@ を使います。フックと MCP サーバーは自動で見つけます。",
         "49152는 다른 프로세스(대개 macOS의 rapportd)가 쓰고 있어 %@을(를) 사용합니다. 훅과 MCP 서버가 자동으로 찾습니다."),
    "Hook: %@": ("钩子：%@", "フック：%@", "훅: %@"),

    # Settings
    "Settings": ("设置", "設定", "설정"),
    "Settings…": ("设置…", "設定…", "설정…"),
    "Settings: language, keep-awake, lock server": ("设置：语言、保持唤醒、锁服务", "設定：言語、スリープ防止、ロックサーバー", "설정: 언어, 깨어 있음, 잠금 서버"),
    "General": ("通用", "一般", "일반"),
    "Language": ("语言", "言語", "언어"),
    "Same as macOS": ("跟随 macOS", "macOS と同じ", "macOS와 같게"),
    "VibeAirbag restarts to switch language": ("切换语言时 VibeAirbag 会重新启动", "言語を切り替えると VibeAirbag が再起動します", "언어를 바꾸면 VibeAirbag이 다시 시작됩니다"),
    "Keep the Mac awake while AI agents are running": ("AI 代理运行时保持 Mac 唤醒", "AI エージェントの実行中は Mac をスリープさせない", "AI 에이전트가 실행되는 동안 Mac 깨어 있음 유지"),
    "Loop breaker": ("死循环熔断", "ループ遮断", "루프 차단"),
    "Trips on 3 reverts in 5 min, 6 edits with no change, or more than 40 edits per minute on one file":
        ("同一文件 5 分钟内被改回 3 次、连续 6 次修改没有变化，或每分钟超过 40 次修改时触发",
         "同じファイルで 5 分以内に 3 回戻される、変化のない編集が 6 回続く、または 1 分間に 40 回を超える編集で作動",
         "한 파일이 5분 안에 3번 되돌려지거나, 변화 없는 편집이 6번 이어지거나, 1분에 40번을 넘게 편집되면 작동"),
    "Lock auto-release": ("锁自动释放", "ロックの自動解除", "잠금 자동 해제"),
    "%@ seconds": ("%@ 秒", "%@ 秒", "%@초"),
    "Lock Server": ("锁服务", "ロックサーバー", "잠금 서버"),
    "Address": ("地址", "アドレス", "주소"),
    "Hook script": ("钩子脚本", "フックスクリプト", "훅 스크립트"),
    "Data": ("数据", "データ", "데이터"),
    "Show in Finder": ("在访达中显示", "Finder で表示", "Finder에서 보기"),
    "Config backups": ("配置备份", "設定のバックアップ", "설정 백업"),
    "Version": ("版本", "バージョン", "버전"),
    "Source": ("源码", "ソースコード", "소스 코드"),
    "Re-arm the airbag and let agents edit again": ("重新就绪气囊，让代理恢复修改", "エアバッグを再設定して、エージェントの編集を再開します", "에어백을 재설정하고 에이전트 편집을 다시 허용합니다"),
    "Reset Airbag": ("重置气囊", "エアバッグをリセット", "에어백 재설정"),

    # Trip reasons (UI wording; the API keeps English)
    "Edit loop on %@: it went back to an earlier version %@ times": ("%@ 陷入修改死循环：已 %@ 次回到之前的版本", "%@ で編集ループ：以前の版に %@ 回戻りました", "%@ 편집 루프: 이전 버전으로 %@번 돌아갔습니다"),
    "Tug-of-war on %@: %@ keep reverting each other (%@ reverts)": ("%@ 上的拉锯战：%@ 在反复撤销对方的修改（%@ 次）", "%@ で綱引き：%@ が互いの変更を戻し合っています（%@ 回）", "%@ 줄다리기: %@이(가) 서로의 변경을 계속 되돌리고 있습니다 (%@번)"),
    "No progress on %@: %@ edit attempts in a row left it unchanged": ("%@ 没有进展：连续 %@ 次修改都没有改变它", "%@ に進展なし：%@ 回続けて編集しても変化がありません", "%@ 진척 없음: %@번 연속 편집해도 바뀌지 않았습니다"),
    "Runaway edits on %@: %@ edit requests in 60s": ("%@ 修改失控：60 秒内 %@ 次修改请求", "%@ で編集が暴走：60 秒で %@ 回の編集リクエスト", "%@ 편집 폭주: 60초에 편집 요청 %@번"),
    "%@. Review it, then press Reset Airbag.": ("%@。检查一下，然后点“重置气囊”。", "%@。内容を確認してから「エアバッグをリセット」を押してください。", "%@. 확인한 뒤 '에어백 재설정'을 누르세요."),
}

LANGS = ["zh-Hans", "ja", "ko"]
ROOT = os.path.join(os.path.dirname(__file__), "..", "Resources", "Localizations")

def esc(s):
    return s.replace("\\", "\\\\").replace('"', '\\"').replace("\n", "\\n")

if __name__ == "__main__":
    for i, lang in enumerate(LANGS):
        d = os.path.join(ROOT, f"{lang}.lproj")
        os.makedirs(d, exist_ok=True)
        lines = [f"/* VibeAirbag UI strings ({lang}). Generated by tools/strings.py. */", ""]
        for k in sorted(T):
            lines.append(f'"{esc(k)}" = "{esc(T[k][i])}";')
        open(os.path.join(d, "Localizable.strings"), "w").write("\n".join(lines) + "\n")
    os.makedirs(os.path.join(ROOT, "en.lproj"), exist_ok=True)
    open(os.path.join(ROOT, "en.lproj", "Localizable.strings"), "w").write(
        "/* English is the development language: keys are the English text. */\n")
    print(f"wrote {len(T)} strings x {len(LANGS)} languages")
