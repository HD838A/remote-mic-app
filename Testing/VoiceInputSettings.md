# 语音输入设置测试手册

## 适用范围

- 适用版本或分支：包含「语音输入」设置页的候选构建。
- 覆盖：新页导航、三列布局、语音输入工具 / Vokie / Typeless 顺序与能力摘要、已移除工具的旧值回退、第一步「官网」入口、Typeless 三个主模式（无自定义模块）、Vokie 按住引导、Typeless 专用 Fn 点按门控、语音键切换、自动切换输入法下拉列表与当前输入法显示、工具/目标切换快捷键提示、公开 App 动作、配置导入导出。
- 不覆盖：其他 App 的私有配置、按 App 分语音工具、移动端语音语义、RC003 续录和蓝牙协议。

## 测试前准备

1. 安装候选 `SayAll.app` 和对应的 SayAll 虚拟麦克风；旧安装显示 `MiRemoteV 2ch` 时同样可用。
2. 准备至少一只真实遥控器，并授予蓝牙、输入监控和辅助功能权限。
3. 准备至少一个真实语音工具：Typeless 或一个按住说话工具。
4. 准备真实输入框，确认目标工具能看到 SayAll 虚拟麦克风。
5. 仅在测试构建中使用脱敏设置；不要导出或上传真实账号、设备身份、快捷键或用户文字。

## 页面与导航

1. 打开设置窗口，查看侧边栏。
   - 预期：「语音输入」位于「按键」下方、其他固定页之前；点击后进入独立页面。
   - 预期：⌘0 进入语音输入页；既有页签的 ⌘1–⌘9 仍指向原页面。
2. 返回「按键」，点击画布上的语音键。
   - 预期：直接进入「语音输入」页；按键页不出现第二份语音设置面板。
3. 在真实生产最小窗口 `1067 × 760` 下逐项点击侧边栏入口。
   - 预期：导航行、页头、语音键控件、三列内容和纵向滚动不裁切；窗口尺寸不变化。
4. 切换中文/英文、浅色/深色。
   - 预期：中文最终字号不小于 12pt；官网、模式、提示和按钮不截断；深色模式下状态胶囊和选中键仍有足够对比度。
5. 放大窗口到 1600pt 宽。
   - 预期：三列内容保持最大宽度 1110pt 并居中，两侧留白；列内正文不被拉成长行；纵向滚动正常。

失败判定：出现两处语音编辑入口、按键页常驻语音面板、侧边栏顺序错误、内容被裁切、中文小于 12pt 或宽窗口内容横跨整屏。

## 三列布局与页头

1. 打开语音输入页。
   - 预期：页头只有标题和当前工具摘要，不重复输入设备名称、连接胶囊或语音键提示；页头下方显示测试输入框和友好的占位提示。
   - 预期：第一列为选择语音工具、安装状态和工具动作结果，工具卡左侧选择指示为紧凑圆形；第二列为语音触发键、当前工具能力说明和模式；选择语音输入工具时第二列底部显示自动切换输入法；第三列顶部仅 Vokie/Typeless 显示工具状态卡，卡片不重复显示工具名称，其下为一次性设置、每次使用说明和当前触发摘要。语音输入工具不显示重复的手动配置卡。Typeless 额外显示 Fn 点按。
2. 连接真实遥控器，再断开。
   - 预期：页头不变；连接状态由中间能力卡和右侧阻断卡表达，不出现伪造的绿色已连接状态。
3. 选择 Vokie。
   - 预期：工具卡和能力卡表达按住说话语义，不显示「自动模拟 Fn」。

失败判定：页头重复输入设备或连接文案、三列内容重复、语音键仍出现在独立第二面板或页脚。

## 顶部测试输入框

1. 进入「语音输入」页，查看页头下方的输入框。
   - 预期：显示标题和占位提示；不显示额外说明文字或「仅本页」标记；打开页面时自动聚焦输入框；不保存内容。
2. 点击输入框，手动输入一段文字，再点击清空按钮。
   - 预期：聚焦时边框高亮；输入内容可编辑；点击清除后输入框恢复占位提示。
3. 让真实语音工具向该输入框输出文字，然后切换到其他设置页再返回。
   - 预期：真实语音文字可进入该输入框；离开页面后测试内容清空，不写入配置，不出现在日志中。
4. 在系统设置中更换 macOS 强调色后重新打开页面。
   - 预期：页面强调色和侧边栏「语音输入」选中态都跟随系统强调色，不固定为蓝色。

失败判定：测试框遮挡页头或三列布局、占位提示不友好、测试内容被持久化或记录到日志、清空按钮不可用。

## 工具选择与官网入口

1. 依次选择语音输入工具、Vokie、Typeless。
   - 预期：可见顺序固定为语音输入工具、Vokie、Typeless；只有当前工具显示选中状态；无额外「当前」角标。豆包输入法、微信输入法、Chatterfly 和千问不显示。
   - 预期：仅选择 Vokie 或 Typeless 不会自动打开对应应用；只有点击「打开应用」才启动。
2. 在首次设置选择豆包、微信、其他或未选择，并且没有显式保存过 Vokie/Typeless。
   - 预期：设置页默认选中语音输入工具。
3. 用旧配置分别保存 `doubao`、`weixin`、`chatterfly` 后重新启动。
   - 预期：设置页回退到语音输入工具；页面不出现对应工具卡、官网或输入法动作。
4. 对已安装的 Vokie 和 Typeless 查看第一步工具卡，并分别退出、打开应用。
   - 预期：只有选中的工具卡片右上角显示「未打开」或「已打开」，未选中的工具卡片不显示状态；未运行时为红色「未打开」，运行中为绿色「已打开」，退出或打开应用后状态即时更新；第三列状态卡徽标同步在「已安装」与「已打开」之间切换，运行后「打开」按钮不再使用警告红色；选中的已安装工具在状态下方显示「官网」两个字，使用系统强调色；未选中不显示官网；第二列不再显示官网链接；点击「官网」打开公开官网，不启动或修改第三方 App，不自动安装。
5. 重新打开设置。
   - 预期：上次选择的 Vokie 或 Typeless 仍然选中；已移除工具或未选择时默认为语音输入工具。
6. 卸载 Vokie 或 Typeless 后重新打开页面并选中该工具。
   - 预期：应用工具仍显示，选中后右上角标记灰色「未安装」，并显示「前往下载」；未选中不显示状态；不应假装可以打开设置。

失败判定：工具顺序错误、官网链接错误、打开私有页面、选择工具时自动打开应用、选择未持久化或默认值错误、已移除工具重新显示、缺失应用被静默隐藏。

## Typeless 模式

1. 选择 Typeless，确认语音键为 Fn。
   - 预期：默认选中「Fn 语音输入」；「Fn 语音输入」「翻译」「问任何问题」三个主模式均可见；第二步不显示「自定义」行、「自定义触发」卡、重复的「语音键模拟 Fn 点按」开关、摘要或说明卡，模式卡高度紧凑。
2. 选择「翻译」。
   - 预期：预览显示 Fn + Left Shift → Fn；一次性设置说明翻译快捷键和虚拟麦克风。
3. 选择「问任何问题」。
   - 预期：预览显示 Fn + Space → Fn。
4. 用旧配置保存 `voiceInputMode=custom` 后重新打开语音输入页。
   - 预期：页面回退到「Fn 语音输入」，不显示自定义入口或自定义触发卡。
5. 把语音键切换到 Command，再切回 Fn。
   - 预期：非 Fn 时模式禁用并显示「需要 Fn 语音键」提示；切回 Fn 后自动启用 Fn 点按，模式恢复可用。
6. 用真实 Typeless 验证基础、翻译、询问的开始、结束、快速按放、连续会话和尾音完整。
   - 预期：每次只产生一组正确触发；松键后尾音不丢失；没有静默混发 Fn/组合。

失败判定：模式缺失、默认不是基础模式、组合键/结束键错误、裸字符被接受、会话中混发触发、首字明显延迟或尾音丢失。

## Vokie 按住说话

1. 选择 Vokie。
   - 预期：不显示 Typeless 预设；说明 Vokie 使用自己的按住说话规则。
2. 按页面提示在 Vokie 中选择 SayAll 虚拟麦克风，并让 Vokie 语音键与 SayAll 当前语音键一致。
3. 用真实遥控器按住、说话、松开。
   - 预期：Vokie 按自己的按住/松开规则进入和结束；SayAll 不声称已修改 Vokie 设置。

失败判定：显示 Typeless 预设、快捷键对齐提示错误、Vokie 没有收到声音或页面声称自动完成第三方配置。

## 语音输入工具与自动切换输入法

1. 选择「语音输入工具」。
   - 预期：中间列只显示当前语音键的按住/松开语义和「自动切换输入法」卡；不显示「自定义触发」卡或「录入快捷键」入口；不出现 Fn 点按模拟开关。
2. 确认自动切换默认关闭。
   - 预期：目标行显示「开启后可选择」；右侧显示「关闭时不影响当前输入法」；卡片内仍显示「当前输入法」行和系统当前来源名称。
3. 开启自动切换但不选择目标，再尝试一次软件语音触发。
   - 预期：卡片显示橙色「请选择需要自动切换的输入法」；软件语音触发不发送语音键，日志记录 `source_prepare_failed`。
4. 选择目标，展开目标来源下拉列表。
   - 预期：当前输入法行显示系统当前来源名称并与「当前」标记对应；列表直接在卡片内向下展开，不是带箭头的 popover 弹窗；第一项没有边框或焦点描边；只列出系统已启用且可选择的来源；当前系统来源带「当前」标记，当前选中目标的勾选在右侧；不启用、不安装、不打开第三方来源；不显示已移除工具或品牌专属入口；每次展开都重新读取列表并记录 `VOICE INPUT source_catalog refresh trigger=menu_open count=... target_configured=... target_available=...`。
   - 预期：首次从「选择输入法」选定第一个目标时不显示切换提示。
5. 选择一个有效目标，再用真实遥控器按住语音键说话并松开。
   - 预期：软件语音触发前先切换到目标；目标确认选中后才发送语音键；结束后音频尾部排空才恢复原输入法。
   - 预期：恢复不是松键立即发生；第一段和最后一段文字都不丢失；Fn、左 Command、右 Command、左 Option、右 Option 实际切换且开启恢复时都会等待 1.5 s 有界提交窗口再恢复，日志出现对应 `mode` 的 `voice_key_release`；关闭恢复选项时不等待该窗口。
6. 单独按 Mac 自带键盘 Fn 或物理 Fn（不开始语音会话），再松开。
   - 预期：当前输入法不切换，日志只记录 `VOICE INPUT function_key edge=down/up`，不出现 `source_prepare` 或 `source_restore`。
7. 把目标设为豆包输入法，当前输入法设为其他输入法，关闭豆包输入法的全局快捷键；选中「语音输入工具」、语音键为 Fn，连续 10 次按住遥控器语音键并松开。
   - 预期：每次发生输入源切换时先切到豆包输入法并确认选中，经过 `source_ready_settle` 有界就绪窗口后再发送软件 Fn 按下；松键排空后发送 Fn 释放，等待 1.5 s 有界提交窗口后再恢复原输入法；每次都能唤起豆包语音，文字正常提交，不留下带下划线的未完成组合状态，并且原输入法稳定恢复，不被后续会话继续卡在豆包。
   - 日志顺序：`VOICE INPUT source_prepare phase=requested`（含 `target_present/target_enabled/target_select_capable/target_keyboard` 与 `error_domain/error_code`）→ `source_prepare phase=completed result=selected` →（实际切换时）`source_ready_settle mode=automatic` → `source_ready trigger=software_fn_hold source_switched=true` → `VOICE KEY fn_submit mode=fn edge=down ... event_type=... event_flags=...` → 松键后 `fn_hold phase=released` 与 `fn_submit edge=up` → `voice_key_release phase=scheduled mode=fn` → `voice_key_release phase=settled mode=fn` → `source_restore`；不得在 `source_prepare` 前出现 `fn_submit edge=down`，`fn_observe synthetic=true` 不得触发 `VOICE INPUT function_key edge=down/up`，也不得在 `voice_key_release phase=settled` 前恢复输入源。
   - 同时记录 `ATVV AUDIO diagnostic ... software_down_to_first_pcm_ms`、`source_prepare elapsed_ms` 和 `source_ready_settle settle_ms`，确认软件 Fn 与首 PCM 延迟满足首字延迟要求。
8. 在第一次会话松键后的 1.5 s 提交窗口内再次按下遥控器语音键，说一句短话并在窗口结束前松开；连续重复 3 次。
   - 预期：第二会话及后续会话复用仍在目标来源的管理会话，不重新切换来源；每次松键都必须等待完整 1.5 s 提交窗口再恢复原输入法；日志中每次释放都出现 `voice_key_release phase=scheduled ... settle_ms=1500`，不得因 `source_switched=false` 在释放后立即 `source_restore`。
9. 关闭恢复选项后重复一次。
   - 预期：结束后保持目标输入法。
10. 在会话开始前改选另一个输入法，再开始语音。
    - 预期：切换到卡片选择的目标，不保留上一次目标。
11. 在语音会话中由用户主动切换到第三个输入法，再结束。
    - 预期：结束时不覆盖用户当前输入法。
12. 保持自动切换卡与目标列表展开，在系统设置中停用或移除目标，再返回本页；然后收起并重新展开列表。
    - 预期：收到系统启用来源变化通知或重新展开列表时刷新；已停用/移除条目不再可选，已选目标立即显示橙色不可用提示；不静默假装切换成功；软件触发路径不发送语音键。
    - 预期：日志出现 `VOICE INPUT source_catalog refresh trigger=enabled_sources_changed|menu_open count=... target_configured=true target_available=false`；语音按下失败时 `source_prepare phase=requested` 带 `target_present/target_enabled/target_select_capable`，若系统选中返回错误则带 `error_domain=os_status error_code=...`，日志不包含来源 ID 或名称。
13. 使用 Fn、左 Command、右 Command、左 Option、右 Option 分别重复一次。
    - 预期：五种键都在确认目标输入源选中后才发送软件语音键并正常结束；实际切换后都出现 `voice_key_release phase=scheduled/settled mode=<模式>` 后再 `source_restore`；语音键日志带 `event_type` 与 `event_flags`；模块不出现自定义触发录入。
14. 在自动切换开启时，把目标从已选来源改选为另一个来源。
    - 预期：测试框与三列之间出现提示条，标题和说明点名前一个目标的系统显示名；提示条位于页面内，不使用 popover 或 sheet；目标列表收起并显示新目标；「当前输入法」行保持显示系统当前来源，不因改目标而变化。
    - 预期：目标切换提示不提供「打开」按钮；点击「查看步骤」展开该前一个来源对应的两条步骤，点击「收起步骤」收起；步骤文字提及前一个来源名称。
    - 预期：点击「我已关闭」或关闭按钮后提示收起；再次改回同一目标对时不再提示；改选到另一个目标对时仍显示新提示。
15. 把目标从一个来源改为另一个，出现目标切换提示后立即关闭自动切换开关。
    - 预期：目标切换提示立即收起，目标列表关闭，且该提示不被记为已关闭；重新打开自动切换后不自动弹出旧提示。
16. 保持页面打开，使用系统输入菜单或 Mac 键盘手动切换到另一个输入法，再切回。
    - 预期：「当前输入法」行随系统当前来源更新，不需要重新进入页面；目标列表中的「当前」标记同步更新；不触发目标切换提示，不改变已保存目标，不写入来源名称或 ID 到日志。

失败判定：自动切换卡出现在 Typeless/Vokie、默认开启、目标未选也声称生效、切换后未确认就发送软件语音键、松键立即恢复、连续快速会话第二次释放立即恢复、丢失尾字、覆盖用户主动切换、目标失效仍显示成功、单独按 Fn 不进入语音会话时切换了输入法、首次选择目标也弹提示、关闭开关后目标提示残留、当前输入法不更新或写入日志、出现自定义触发录入。

## 切换快捷键提示

1. 初次进入语音输入页，观察测试框下方。
   - 预期：不显示切换提示；点击当前已选工具不显示提示。
2. 从 Vokie 切换到 Typeless，再依次切换到语音输入工具、Vokie。
   - 预期：提示条出现在测试框与三列指南之间；前一个工具为 Vokie 时标题为「先关闭 Vokie 的 Fn 快捷键」，说明提示先关闭或改掉 Fn，步骤包含从菜单栏打开 Vokie 设置并改掉快捷键；已安装时显示「打开 Vokie」，点击只通过公开 Launch Services 打开/激活 Vokie，不声称打开其设置。
   - 预期：前一个工具为 Typeless 时标题为「先关闭 Typeless 的 Fn 快捷键」，说明同时提醒检查翻译和询问快捷键，步骤包含打开 Typeless 快捷键设置、改掉语音快捷键 Fn、检查翻译和询问快捷键；已安装时显示「打开 Typeless」，点击只打开/激活 Typeless。
   - 预期：前一个工具为语音输入工具时标题为「先取消之前工具的 Fn 快捷键」，说明提醒取消之前语音输入工具里的 Fn，步骤包含打开之前使用的语音输入工具并取消绑定 Fn；不显示「打开」按钮。
3. 对每个提示点击「查看步骤」，再点击「收起步骤」。
   - 预期：步骤在提示条内展开/收起；展开后出现「我已关闭」；收起仍保留提示条；提示条和步骤文字中文最终字号不小于 12pt。
4. 点击关闭按钮两次场景：先展开步骤点击「我已关闭」，再切一次工具并点击关闭按钮。
   - 预期：两种操作都收起提示；当前页面会话内再次形成同一组切换对时不重复提示；切换到另一组切换对仍显示新提示；重新进入语音输入页或在页面内重新初始化后不保留旧关闭记忆（会话级）。
5. 在浅色和深色、中文和英文、生产最小窗口 `1067 × 760` 及宽窗口下重复第 2–4 步。
   - 预期：提示条按钮、标题、说明和步骤不裁切、不重叠、不遮挡三列内容；页面可纵向滚动到三列底部；英文长说明可换行；不使用 popover 或 sheet。
6. 在语音会话锁定期间点击工具卡。
   - 预期：工具不切换，也不出现切换提示。
7. 检查日志。
   - 预期：出现 `VOICE INPUT switch_hint phase=presented|suppressed|expanded|collapsed|dismissed kind=tool previous_tool=<...> current_tool=<...>` 或 `kind=input_source`；目标切换提示不包含来源名称或 ID；不记录用户文字、菜单标题或第三方私有状态。
   - 点击「打开 Vokie/Typeless」沿用 `VOICE INPUT TOOL action=activate tool=<...> result=<...>`。

失败判定：初次进入就显示提示、前一个工具或名称错误、步骤和操作不匹配、提示遮挡布局、按钮不可点击、关闭记忆在另一组切换对错误抑制、目标切换提示记录来源名称或 ID、出现 popover 或 sheet、读取或修改第三方私有数据。


## 工具操作与设置入口

1. 退出 Typeless 和 Vokie，选中已安装的 Typeless，查看第三列顶部工具状态卡。
   - 预期：「打开 Typeless」按钮以红色提示；点击后打开/激活 Typeless，按钮恢复正常；工具状态卡不显示「打开应用」或「打开「Typeless」设置」。
2. 退出 Vokie，选中 Vokie。
   - 预期：第三列工具状态卡只显示「打开 Vokie」，按钮以红色提示；打开 Vokie 后恢复正常，不显示「打开应用」或「打开「Vokie」」。
3. 选中「语音输入工具」。
   - 预期：第一步卡片和第三列工具状态卡都不显示「手动配置」；工具状态卡不显示打开应用或设置按钮；不猜测第三方入口。
4. 检查日志。
   - 预期：只记录工具、动作和结果；不记录菜单标题、设置内容、路径或第三方私有状态。

失败判定：读取或修改第三方私有文件、把「已打开应用」写成「已打开设置」、工具状态卡出现「打开设置」链接、没有权限仍声称设置已打开、出现已移除工具的输入法动作。

## 语音键与 Chromecast

1. 选中 Typeless，确认 Fn 快捷键被豆包输入法占用且 Typeless 尚未打开；按住遥控器语音键再松开，不点击页面其他控件。
   - 预期：按住期间第一步工具卡禁用；松手并等 Fn 点按尾部音频排空后，第一步工具卡自动恢复正常，可立即点击切换工具；重复多次结果一致。
2. 分别选择 Fn、左右 Command、左右 Option。
   - 预期：按住工具说明更新为当前键名；Typeless 在非 Fn 时显示「需要 Fn 语音键」并阻止可用的 Fn 点按模式。
3. 连接 Chromecast，查看语音输入页；再选中另一台遥控器档案后返回查看。
   - 预期：Chromecast 已连接时，语音键区域显示「按住说话 / 按一次说话」控制，不因选中其他遥控器而消失；按键页点击语音键只进入本页，不再显示第二份面板。
   - 依次切换到 Vokie、Typeless：Chromecast 模式控制仍显示；Vokie 不显示「当前遥控器不支持按住」错误；Typeless 第二步保持紧凑，不显示重复的 Fn 点按开关或说明卡，Chromecast 的语音行为由「语音键模式」控制。
4. 在真实 Chromecast 上分别测试两种语音模式。
   - 预期：开始和结束语义与设置一致；不伪造设备能力。

## 配置导入导出与日志

1. 导出完整配置与普通配置，确认包含语音工具、Typeless 模式和自动切换开关/目标/恢复选项；旧配置中的触发字段仍可兼容读取。
2. 在另一份隔离设置中导入。
   - 预期：工具、模式、触发和自动切换三项设置恢复；旧配置中的 `doubao`、`weixin`、`chatterfly` 归一为语音输入工具；普通配置导入中的无效工具或模式字段被丢弃并报告，不破坏其他绑定。完整备份遇到未知枚举时在写入前整体失败。
3. 语音会话进行中尝试导入或修改语音设置。
   - 预期：被拒绝或等待会话结束；开始和结束不混用两套触发。
4. 检查日志。
   - 预期：只出现稳定工具/模式标识、`has_function`、修饰键数量和结果；没有完整快捷键、用户文字、设备身份或第三方 App 内容。

## 自动化与真实环境边界

- 自动化覆盖：工具/模式持久化、公开安装探针、设置目的地、工具列表隐藏规则、官网常量、触发计划、自动切换默认/持久化/延迟恢复/用户换源、当前输入源展示与目标切换、切换提示展示/展开/关闭记忆与日志隐私边界、会话内触发固定、配置导入导出、侧边栏和页面静态结构。
- 静态截图：使用生产 `SettingsScreenshotRenderer` 的 `SECTION=voiceInput`，至少覆盖中文浅色/深色（Typeless）、英文浅色（Typeless/Vokie）、语音输入工具的自动切换关闭/开启/目标不可用、当前输入法与目标切换提示、工具切换提示、工具缺失、最小生产窗口 `1067 × 760` 和宽窗口 `1600 × 1200`；只证明静态 UI。
  - 夹具：`REMOTE_MIC_SETTINGS_SCREENSHOT_VOICE_TOOL_AVAILABILITY=none|all|typeless_missing|vokie_missing`、`REMOTE_MIC_SETTINGS_SCREENSHOT_REMOTE_MODEL=rc003`、`REMOTE_MIC_SETTINGS_SCREENSHOT_REMOTE_CONNECTED=1`、`REMOTE_MIC_SETTINGS_SCREENSHOT_VOICE_CHROMECAST=1`、`REMOTE_MIC_SETTINGS_SCREENSHOT_AUTO_INPUT_SOURCE=on|off`、`REMOTE_MIC_SETTINGS_SCREENSHOT_AUTO_INPUT_SOURCE_ID=<system input source id>`、`REMOTE_MIC_SETTINGS_SCREENSHOT_AUTO_INPUT_RESTORE=on|off`、`REMOTE_MIC_SETTINGS_SCREENSHOT_INPUT_SOURCE_NAMES="来源 A|来源 B|来源 C"`、`REMOTE_MIC_SETTINGS_SCREENSHOT_CURRENT_INPUT_SOURCE_INDEX=0`、`REMOTE_MIC_SETTINGS_SCREENSHOT_CURRENT_INPUT_SOURCE_NAME=<display name override>`、`REMOTE_MIC_SETTINGS_SCREENSHOT_INPUT_SOURCE_LIST_EXPANDED=1`、`REMOTE_MIC_SETTINGS_SCREENSHOT_SWITCH_HINT_PREVIOUS_TOOL=other|vokie|typeless`、`REMOTE_MIC_SETTINGS_SCREENSHOT_SWITCH_HINT_PREVIOUS_TARGET=<previous target display name>`、`REMOTE_MIC_SETTINGS_SCREENSHOT_SWITCH_HINT_EXPANDED=1`、`REMOTE_MIC_SETTINGS_SCREENSHOT_LANGUAGE=zh-Hans|en`、`REMOTE_MIC_SETTINGS_SCREENSHOT_APPEARANCE=light|dark`。
  - 截图夹具只用于脱敏离屏渲染：`INPUT_SOURCE_NAMES` 存在时，目标输入源列表、当前输入法行和切换提示使用中性名称「来源 A / 来源 B / 来源 C」，并默认将已保存目标设为 `screenshot.source.1`；正常启动不设置这些环境变量。截图仍需以 PR 附件或持久链接提供，图片字节不入库。
- 真实设备：遥控器按键、RC003 收音、虚拟麦克风、Typeless/语音输入工具文字上屏、权限拒绝与恢复必须人工完成。
- 未完成上述真实环境矩阵时，只能称为候选，不得宣称正式兼容或发布完成。

## 2026-12-13 重新设计候选记录

- 自动化结果：见 PR 描述和最终测试输出；不得把构建或静态检查写成真机通过。
- 2026-12-13：从页面移除豆包输入法、微信输入法和 Chatterfly；旧本地值、旧配置导入值归一为语音输入工具。页面顺序改为语音输入工具、Vokie、Typeless；只有曾经显式选择 Vokie/Typeless 时保留该选择，其余默认语音输入工具。输入法切换和键盘设置动作随之移除。Fn 点按模拟改为 Typeless 专用；语音输入工具改用当前语音键的按住/松开语义，不再提供自定义触发录入。
- 2026-12-16：语音输入工具第 2 栏新增「自动切换输入法」；默认关闭，目标来自系统输入源，结束后音频排空再恢复。真实 RC003、音频、目标工具文字上屏和 Fn 透传边界仍待现场验收。
- 2026-12-17 审查修复：未选择目标按不可用处理并阻断软件触发；语音会话真正结束后释放显式输入源 owner；只按 Fn 而未开始语音会话时松键立即恢复，不等待不存在的音频排空；移除残留的侧边栏数字徽标代码。
- 2026-12-17 二次审查修复：软件触发 Fn 注入失败时清理自动切换会话；会话先结束、Fn 后松开时仍等待音频排空；切换失败或激活超时在卡片显示错误；恢复后确认当前输入源并记录 `unconfirmed`；补齐激活超时、恢复失败和时序回归测试。
- 2026-12-17 同步 main 修复：Chromecast 档案下 Typeless 保留「语音键模拟 Fn 点按」开关并显示适用范围说明；Chromecast 语音键模式控件位于其上方。
- 2026-12-17 界面精简：目标输入法勾选移到右侧；自动切换卡移除重复说明和正常状态行；选中的语音触发键和自定义开关使用系统强调色；Typeless 第二步移除重复 Fn 点按开关和说明卡并压缩模式卡高度；未运行的 Vokie/Typeless「打开 <工具名>」按钮标红。
- 2026-12-17 反馈调整：Vokie/Typeless 官网入口移到第一步状态下方，只显示「官网」并使用系统强调色；目标输入法改为卡片内下拉列表，去掉 popover 边框和第一项描边；去掉 Typeless 自定义模式和自定义触发模块；修复 Fn 点按排空结束后第一步工具卡仍置灰的问题。
- 2026-12-17 状态简化：第一步 Vokie/Typeless 卡片右上角改为灰色「未安装」、红色「未打开」、绿色「已打开」三种状态，不再显示「已安装」；应用启动或退出时即时刷新。
- 2026-12-17 反馈调整：三种状态和官网只对选中的 Vokie/Typeless 显示；移除语音输入工具的「手动配置」状态；测试输入框占位改为「鼠标放到这里」。
- 2026-12-17 自动切换修复：语音输入工具 + Fn + 自动切换时中和物理语音键，确认目标输入法后由软件按下/释放 Fn；补充 source_prepare 耗时、source_ready 触发路径、fn_hold 和映射回退日志。
- 2026-12-17 自动切换收尾修复：软件 Fn 释放后等待 session tap 观察到释放并保留 200 ms 目标输入法处理窗口，再恢复原输入法，修复豆包输入法文字停在未提交下划线状态。
- 2026-12-18 自动切换启动与恢复修复：全局 Fn 观察忽略合成 Fn 边沿，避免 `.functionKey` 所有者残留阻塞恢复；实际切换输入源后增加 120 ms 有界就绪窗口再发送软件 Fn；新增 `source_ready_settle` 日志。Code review 后将释放收尾简化为排空并释放 Fn 后的 300 ms 有界提交窗口，不再依赖 session tap 观察合成 Fn 释放，保留既有映射复核逻辑。
- 2026-12-18 复核修复：普通配置导入保留自动切换开关、目标和恢复选项；单独按物理 Fn 不再提前切换输入源，显式语音会话在 Fn 仍按住时补齐物理所有者；软件 Fn 就绪窗口在松键中止时显式完成排空恢复；Typeless 翻译启动改为有效的 Fn+左 Shift 修饰键序列，自定义按住触发释放不再携带已释放修饰键。
- 2026-12-16 截图：生产 `SettingsScreenshotRenderer` 的 voiceInput 分区，1067×760，2134×1520 PNG；覆盖中文浅色关闭/开启/目标不可用、中文深色关闭/开启、英文浅色开启。存在仓库外 `~/Pictures/SayAllEvidence/voice-input-settings-20261212/auto-switch-evidence/`，索引见 [`Screenshots/auto-input-switch-20261216/manifest.json`](../Screenshots/auto-input-switch-20261216/manifest.json)。截图只证明静态布局和夹具状态。
- 2026-12-16 Chromecast 截图：生产 `SettingsScreenshotRenderer` 的 voiceInput 分区，Chromecast 已连接夹具，1067×760（2134×1520 PNG），显示第二列「按一次说话 / 按住说话」。存在仓库外 `~/Pictures/SayAllEvidence/voice-input-settings-20261212/chromecast-evidence/`，索引见 [`Screenshots/voice-input-chromecast-20261216/manifest.json`](../Screenshots/voice-input-chromecast-20261216/manifest.json)。截图只证明静态布局和夹具状态，不替代 Chromecast 真机验收。
- 2026-12-16 测试输入框截图：生产 `SettingsScreenshotRenderer` 的 voiceInput 分区，1067×760（2134×1520 PNG），显示页头下方测试输入框和占位提示。存在仓库外 `~/Pictures/SayAllEvidence/voice-input-settings-20261212/voice-test-evidence/`，索引见 [`Screenshots/voice-test-input-20261216/manifest.json`](../Screenshots/voice-test-input-20261216/manifest.json)。
- 离屏截图：`~/Pictures/SayAllEvidence/voice-input-settings-20261212/redesign/` 下的 `default-other-1067`、`default-vokie-1067`、`default-typeless-1067`、`default-other-1600`、`default-other-dark-1067`、`default-other-en-1067`；仅证明 1067/1600 宽度、浅色/深色、中英文和默认/保留 Vokie/Typeless 的静态布局。
- 本机公开 Accessibility 探针：Typeless 的可见「设置…」菜单可被按下并出现独立设置窗口；Vokie 的可见应用菜单没有 Settings/Preferences。
- 2026-12-18 复核修复：自动切换会话以代际令牌隔离旧提交窗口定时器和迟到的音频排空回调；各硬件停止路径在音频排空和软件 Fn 释放后保留 300 ms 有界提交窗口；恢复等待期间的新会话重新准备目标并保留原输入源；快速松键取消激活后的幽灵会话；配置和模式控件在尾部排空与提交窗口期间保持锁定并自动恢复；完整备份恢复同步工具与模式并执行 Fn 点按门控。界面侧补充缺少辅助功能权限时的 Fn 点按说明与授权入口、工具打开失败提示、应用退出后的反馈清理和最小窗口宽度下的状态卡布局约束。
- 2026-12-18 现场反馈修复：提交窗口从 Fn 扩展到左右 Command/Option 软件语音键，统一记录 `voice_key_release`；设置页监听系统已启用输入源变化通知并在展开目标列表时重新读取，记录 `source_catalog refresh`；输入源准备/恢复日志补充目标属性与系统错误码，语音键日志补充实际事件类型与修饰位。公开构建、合并主线后 1930 项完整测试与静态检查通过；真实设备与现场日志复测待完成。
- 2026-12-18 截图与证据：最新生产运行截图以对应 PR 附件为准；`Screenshots/` 下的历史离屏基线只证明当时构建的静态布局，不覆盖提交窗口和恢复状态机修复。
- 2026-12-18 本机 Build 614 复测修复：300 ms 提交窗口不足以等待目标工具提交组合文字（恢复原来源后仍显示下划线组合文字，继续输入时文字消失）；提交窗口调整为 1.5 s（目标工具实测提交耗时约 0.9 s 内），关闭恢复选项时不再进入该窗口。自动化覆盖窗口策略与接线；真机复测待现场确认。
- 2026-12-18 本机反馈调整：语音输入工具第三列不再显示重复的手动配置卡；工具卡左侧选择指示缩小为 14pt；Vokie/Typeless 状态卡不再重复显示工具名称，运行后徽标由「已安装」改为「已打开」且打开按钮变为非警告态。已复核生产 `SettingsScreenshotRenderer` 的 voiceInput 分区：1067×760（2134×1520 PNG），覆盖语音输入工具中文浅色/深色与英文浅色、未连接遥控器阻断态、Vokie 运行态「已打开」和 Typeless 未运行态「已安装/未打开」；实际运行截图见对应 PR 附件，索引见 [`Screenshots/voice-input-duplicate-manual-card-20261218/manifest.json`](../Screenshots/voice-input-duplicate-manual-card-20261218/manifest.json)。
- 2026-12-19 本机 Build 623 复测修复：连续快速会话在第一次 1.5 s 提交窗口内再次开始时，第二会话复用目标来源导致 `source_switched=false`，原实现跳过提交窗口并在释放后 3 ms 恢复原来源，组合文字仍停在未提交下划线状态。修复后复用中的自动切换仍满足提交窗口条件；连续快速会话回归测试覆盖；真机复测待现场确认。见 [Bug 记录](../Bugs/2026-12-19-rapid-voice-session-commit-window.md)。
- 2026-12-19 切换提示与当前输入法：按确认设计稿增加工具切换和目标切换快捷键占用提示条（可展开步骤、打开已安装的 Vokie/Typeless、我已关闭、关闭按钮和当前页面会话内按切换对关闭记忆），并在「自动切换输入法」卡中显示系统当前输入法行与目标列表「当前」标记；点击目标列表改选目标后提示点名前一个目标来源。提示日志只记录工具/阶段/原因码，不记录来源名称或 ID。公开构建、完整公开测试 1943 项/135 suites 与 9 张生产离屏截图通过，截图索引见 [`Screenshots/voice-input-switch-hint-20261219/manifest.json`](../Screenshots/voice-input-switch-hint-20261219/manifest.json)；真实系统输入源切换、第三方应用内关闭快捷键和真实文字上屏仍待现场验收。
- 真实遥控器、翻译与询问触发、按住文字上屏和权限拒绝恢复：待现场验收。
