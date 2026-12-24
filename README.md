# moon-typesense

[![Native client CI](https://github.com/dingjy6/moon-typesense/actions/workflows/ci.yml/badge.svg?branch=main)](https://github.com/dingjy6/moon-typesense/actions/workflows/ci.yml)

MoonBit 原生 Typesense 客户端。用同一套 API 批量写入文档、定位失败行、做关键词检索和向量混合检索。支持一次请求查多个集合。仅依赖 MoonBit 标准库。

**安装**　在已有 MoonBit 应用的根目录执行以下命令，安装 [dingjy6/typesense](https://mooncakes.io/docs/dingjy6/typesense)。

```sh
moon add dingjy6/typesense@0.1.0
```

首版支持 native 目标，使用 MoonBit 1.0.0-rc3（2026-12-22）和 Typesense 30.2 验证。请在应用 `moon.mod` 中设置 `preferred_target = "native"`，再按下文配置 `moon.pkg`。

## 五分钟复现

安装 [MoonBit](https://www.moonbitlang.com/download/) 和 native 编译需要的 C 工具链。在仓库根目录运行以下命令。单元测试无需外部服务，协议检查会在本机临时端口启动一个 HTTP 服务。

```sh
git clone https://github.com/dingjy6/moon-typesense.git
cd moon-typesense
moon check --deny-warn
moon build --target native
moon test
moon run cmd/contract
python3 scripts/package_smoke.py
```

最后一步使用 Python 3 标准库解压本地发布包，在新建的工作区中编译下面的应用示例，不需要登录 Mooncakes。

若装有 Docker，运行 `bash scripts/integration.sh`。脚本启动一次性数据库，执行完整示例，退出时停止容器。数据放在内存文件系统中，主机只映射 127.0.0.1:18108。

也可以用 [Typesense 官方二进制](https://typesense.org/docs/guide/install-typesense.html)。在独立终端执行以下命令，测试完成后按 Ctrl+C 停止实例。密钥仅用于这台临时本机服务。

```sh
typesense-server --data-dir="$(mktemp -d)" --api-address=127.0.0.1 \
  --api-port=18108 --peering-address=127.0.0.1 --peering-port=18107 \
  --enable-cors=false --api-key=local-test-only
```

在仓库中运行 `TYPESENSE_API_KEY=local-test-only moon run cmd/demo`。示例只操作自己新建的集合，校验每一步后输出以下结果。

```text
import: 2 succeeded, 1 failed at index 2
repair: c retrieved with Unicode and newline intact
top hits: filtered keyword=a, vector=c, hybrid=a
errors: empty matches and missing collections distinguished
federated: success, 404, success in input order
stream: 2 batches, failed update at global index 2
cleanup: disposable collection removed
```

## 在自己的项目中使用

用 `moon add` 安装后，应用的 `moon.mod` 会包含 `import { "dingjy6/typesense@0.1.0" }`。在使用客户端的包的 `moon.pkg` 中加入以下配置。若已有 import 区块，把两项依赖合并到原区块中。

```moonbit
import {
  "dingjy6/typesense" @ts,
  "moonbitlang/core/env",
}

supported_targets = "-all+native"
```

假设已有集合 books，文本字段 title，三维向量字段 embedding。向量由调用方提供。以下代码在原生可执行包的入口使用。

```moonbit
async fn main {
  guard @env.get_env_var("TYPESENSE_API_KEY") is Some(key) else {
    fail("Missing TYPESENSE_API_KEY")
  }
  let db = @ts.Client::new("http://127.0.0.1:18108", key, timeout_ms=5000)
  let query = @ts.Search::hybrid(
    "MoonBit", ["title"], "embedding", [1.0, 0.0, 0.0],
    alpha=0.6, k=10, per_page=5,
  )
  let page = db.search("books", query.without_fields(["embedding"]))
  for hit in page.hits {
    println(hit.document.stringify())
  }
}
```

如需联调本地源码，可将仓库目录和应用目录并列放在同一个 MoonBit workspace。父目录 `moon.work` 写入 `members = ["moon-typesense", "app"]`。从 Mooncakes 安装时无需这一步。

## 常用入口

| 任务 | API | 注意事项 |
| --- | --- | --- |
| 检查服务与集合 | health、create_collection、get_collection、delete_collection | 删除会移除全部文档 |
| 读写单条 | upsert、get_document | 指定稳定 id，upsert 会覆盖已有记录 |
| 批量同步 | import_documents、import_stream | 即使 HTTP 200 也要查看 failed |
| 查文本、向量或二者融合 | Search::keyword、vector、hybrid 与 Client::search | 支持分页和 filter_by |
| 并行表达多个独立检索 | multi_search | 结果按输入顺序返回，逐项检查 Ok 或 Err |
| 离线处理响应 | decode_import、decode_search | 接受 JSONL 或单查询 multi_search 响应体 |

更多细节见[完整运行示例](cmd/demo/main.mbt)、[导出的类型与签名](pkg.generated.mbti)及[设计与故障处理](DESIGN.md)。API Key 只放请求头。请勿在不可信网络上使用明文 HTTP，也不要把用户输入直接拼接到过滤表达式中。

[MIT 许可证](LICENSE) · [变更记录](CHANGELOG.md)
