# 构建与发布

当前正式版本使用固定的 Android 签名身份，与开发电脑和代码编写工具无关。

## 日常构建

推送到 `main` 或创建 Pull Request 后，GitHub Actions 会运行静态分析、测试和 ARM64 APK 构建。也可在 Actions 页面手动运行 CI。

Pull Request 构建不读取签名 Secrets。未配置 Secrets 时，CI 构建仅用于验证，不会自动公开发布调试签名包。

## 启用自动签名

由仓库所有者在 [Actions Secrets 设置](https://github.com/bohemoon/LiveBetter/settings/secrets/actions) 中配置：

| 名称 | 内容 |
| --- | --- |
| `KEYSTORE_BASE64` | 现有正式 `.jks` 文件的 Base64 编码 |
| `KEYSTORE_PASSWORD` | 密钥库密码 |
| `KEY_ALIAS` | 正式密钥别名 |
| `KEY_PASSWORD` | 该密钥的密码 |

Base64 是编码。以上内容只存入 Secrets，不提交到代码、更新说明或 Release 附件。密钥另留加密备份；Secrets 不能替代可恢复的离线备份。

工作流会验证 APK 签名证书的 SHA256：

```text
b2f75da57cbd1d186c1b2e48fb8e317e798764b0efa84a61d63afae78efe3e92
```

这是可以公开的证书指纹。后续版本继续使用相同密钥，不能通过修改上述指纹来绕过签名连续性要求。

## 发布新版

1. 更新 `app/pubspec.yaml` 的版本号和构建号，例如 `1.2.0+6`。新增兼容功能增加次版本，修复增加修订版本；构建号始终递增。
2. 新建对应的 `release-notes/v1.2.0.md`，记录功能变化与升级注意事项。
3. 推送代码，等待 `main` 的 CI 通过；首次配置 Secrets 后确认“校验正式签名”步骤通过。
4. 为相同提交创建并推送 `v1.2.0` tag。tag 必须与 pubspec 的版本名称一致。
5. 工作流完成检查、构建、签名校验后，自动发布 APK、SHA256 与更新说明。

未配置 Secrets 时，可在本地使用同一正式密钥构建，验证签名和版本后手动发布。GitHub Release 的安装包与同名 `.sha256` 文件应配套上传。

## 旧版迁移

GitHub 的 v1.0.1 使用旧调试签名，无法直接覆盖升级到 v1.1.0 及之后版本。必须先将 JSON 备份导出到应用目录之外并确认可读取，再卸载旧版、安装新版并导入。具体限制见 [v1.1.0 更新说明](v1.1.0.md)。

v1.1.0 与 v1.2.0 使用同一正式签名，可以直接覆盖升级，无需卸载。v1.2.0 会自动升级数据库，并将 JSON 备份格式升级为 version 5；兼容导入旧版备份，旧版应用无法读取新版备份。不建议降级。详见 [v1.2.0 更新说明](v1.2.0.md)。
