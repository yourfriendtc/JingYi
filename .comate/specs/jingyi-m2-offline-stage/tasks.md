# M2 离线阶段任务计划（jingyi-m2-offline-stage）

- [x] Task 1: 音频采集离线模块
    - 1.1: AudioChunk + PCM16Chunker（40ms/640 采样/1280 字节、小端、sequence、零填充）+ 测试
    - 1.2: MicrophonePermission（AVAudioApplication 状态/请求包装）
    - 1.3: AudioCaptureService（AVAudioSession 只输入配置、inputNode tap 拷贝、串行队列 AVAudioConverter → 16k PCM16、中断/路由/reset、后台挂起/恢复）
    - 1.4: 静音审计：仅采集，无播放/TTS/输出节点/音频文件

- [x] Task 2: 第一段引擎协议 + MockTranslationEngine + 测试
    - 2.1: SpeechTranslationEngine 协议、EngineConnectionState、TranslationEngineEvent
    - 2.2: #if DEBUG MockTranslationEngine（问句 partial→final + 两条陈述、中文、模拟重连、新会话新 id、可注入 sleep）
    - 2.3: MockTranslationEngineTests

- [x] Task 3: 临时字幕舞台 + 模型 + 测试
    - 3.1: @MainActor @Observable SubtitleStageModel（事件订阅、upsert、final 不可变、最近 3 条、状态文案、演示模式）
    - 3.2: SubtitleStageView（暖纸白/墨绿、英文 serif/中文黑体、最近 3 条、无控件、演示模式小字）
    - 3.3: RootView DEBUG 演示接入 / Release 保留占位
    - 3.4: SubtitleStageModelTests

- [x] Task 4: XunfeiWireModels 骨架 + 测试
    - 4.1: XunfeiRequestConfig（集中占位参数，全部标待验证）+ XunfeiRequestFrame + XunfeiWireRequest
    - 4.2: 响应信封/文本 payload Decodable（tts_results 忽略）+ XunfeiWireError + XunfeiWireDecoder（sentenceKey 假设/回退）
    - 4.3: XunfeiWireModelsTests（请求帧 0/1/2/tts 可选、响应解码/tts 忽略、业务/格式错误、sentenceKey、与 assembler 合成联调）

- [x] Task 5: 静态校验与文档收尾
    - 5.1: 更新 M0/M1/rework verify_static.py 以适配 M2 采集符号并保持无声审计
    - 5.2: 新增 jingyi-m2-offline-stage/verify_static.py 并运行全部脚本
    - 5.3: 阶段完成后单次检查 GitHub Actions 状态（不修改 workflow、不重复触发）
    - 5.4: 更新 README、写 summary.md，如实报告未验证项；M1 不标正式通过
