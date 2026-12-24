# 设计与故障处理

这份工程笔记记录协议决策和测试方法。架构设计、实现、测试、文档由 OpenAI Codex 及其子代理参与完成。测试数据为人工构造的三个维度示例，不涉及外部嵌入模型或真实业务记录。

## 从调用到结果

```text
Search::keyword / vector / hybrid
        │ 校验参数，固定数组快照
        ▼
  POST /multi_search ──── HTTP 非 2xx ────► HttpError
        │                                       ▲
        ▼                                       │
  results[i] ── code + error ── 单查询抛出 ─────┘
        │                    └ 多查询保留为 Err
        ▼
  SearchPage ── hits[i] ── document / vector_distance / raw
```

三种模式都使用请求体传递参数，避免将长向量放入 URL。纯向量模式令 q 为通配符。混合模式把文本字段交给 query_by，把向量和 alpha 放入 vector_query。字段名出现在协议表达式内部，需先排除可能改变表达式结构的字符。服务端掌握集合实际维度，模型与库之间的语义兼容性由调用者负责。

搜索结果保留原始 Json。通过 preserve_number_repr 避免把大于 2⁵³ 的整数排序值往返序列化成另一数值。需要精确计算时请使用原始数值表示，转成 Double 仍会丢失整数精度。

## 为什么导入使用两层结果

服务端可以接受整批请求，同时拒绝其中一行。客户端以行序对应原始输入。下表是运行示例时能复现的情况。

| 原下标 | ID | 向量 | 回执 | 处理 |
| --- | --- | --- | --- | --- |
| 0 | a | [1,0,0] | 成功 | 保留 |
| 1 | b | [0,1,0] | 成功 | 保留 |
| 2 | c | [0,0] | 失败 | 改成 [0,0,1] 后单条 upsert |

JSONL 每一行单独编码，文档内的换行会被转义。允许末尾换行，拒绝中间空行、回执缺失或数量多于输入。若容忍错位，自动补偿可能会覆盖另一篇文章。

`import_stream` 逐批消费迭代器。回调只在当前批次的回执完整时触发。以 offset + row.index 定位原始记录。断点存为 offset + report.rows.length() 前，先把该批失败项记入待处理队列。网络超时后当前批次可能已写入，需核对 ID 或使用有明确幂等语义的重放策略。一次调用的数量统计使用 Int32，极大任务应在上游拆分。

## 失败语义

| 情况 | 可观察结果 | 调用方动作 |
| --- | --- | --- |
| 空向量、非有限分量、非法页码或密钥 | InvalidArgument | 修正入参 |
| HTTP 401、403、429、503 等 | HttpError | 看状态码，先检查权限或服务状态 |
| HTTP 200 内的查询级 404 | 单条抛错，多条中的对应槽位为 Err | 其余成功槽位仍可用 |
| HTTP 200 内的行级失败 | ImportReport.failed 大于零 | 根据下标修复 |
| 回执截断、非法 JSON、结果槽位数不符 | InvalidResponse | 不推断行号和成功状态 |
| 超时、连接中断、TLS 失败 | 标准库原始错误 | 核实写入状态再决定是否重试 |

## 安全与边界

- 可信配置指定 origin。远程服务使用 HTTPS，API 密钥应按读写用途限制权限。示例只访问回环地址，集合创建成功后才注册清理动作。
- filter_by 原样透传，使用固定模板或应用侧白名单。服务端错误可能包含原文，日志中避免写入响应体、密钥和原始查询。
- 单个批次和响应在内存中缓冲。按文档体积选择 batch_size，超大文本应额外限制单行大小。没有节点发现、连接池、自动写重试或透明故障转移。
- 当前验证范围是 native、Typesense 30.2、本机 HTTP。TLS 由 MoonBit Core 处理，尚未做真实云端兼容性验证。

## 来源与许可

参照 Typesense 30.2 的 [Collections](https://typesense.org/docs/30.2/api/collections.html)、[Documents](https://typesense.org/docs/30.2/api/documents.html)、[Vector Search](https://typesense.org/docs/30.2/api/vector-search.html) 和 [Federated Search](https://typesense.org/docs/30.2/api/federated-multi-search.html) REST 说明独立实现。未移植其他客户端源码。独立运行的 [Typesense Server](https://github.com/typesense/typesense) 使用 GPL-3.0，客户端不分发该二进制。标准库 [MoonBit Core](https://github.com/moonbitlang/core) 使用 Apache-2.0。客户端源码采用 [MIT](LICENSE)。
