# 为 Tenon 贡献代码

## 第一次贡献

1. 阅读 [双授权说明](README.md#授权) 和 [Tenon 贡献者许可协议 1.0](CLA.md)。你保留著作权，并同意项目方合并使用你的贡献，以及在未来切换许可证或签发闭源商业许可。使用或自行修改 GPL 版本无需签署本协议。
2. 提交 Pull Request 后，自动检查机器人会在 PR 评论区提示确认语，直接回复即可完成 CLA 签署（只需签一次）。如需书面签署，可填写 [CLA.md](CLA.md) 末尾签署页并私下发送至 [shy3130@qq.com](mailto:shy3130@qq.com)。**请勿把私人签署件、证件或密钥放进仓库。**
3. 每次提交使用 `git commit -s` 添加本人的 `Signed-off-by` 署名，等待 `Tenon DCO (Signed-off-by)` 和 `Tenon CLA` 两项检查通过即可合并。

## 每次提交

用 `git config --local user.name` 和 `git config --local user.email` 核对当前身份。两项须与登记的 Git 身份一致，且会写入版本历史。可在本地安装署名检查。

```sh
python3 Scripts/contributions.py install
git commit -s -m "描述本次改动"
```

Git 会在提交说明尾部写入一行，格式如下。

```text
Signed-off-by: Example <user@example.org>
```

本人添加这行署名，即声明对本次贡献有提交权限，已取得必要的第三方授权，已披露限制，并同意按本人已签署的 Tenon CLA 贡献。原始权利人提交自有作品时，以署名确认有权按本项目的双授权条款提供作品。

这是文字声明。无需 GPG 或 SSH 数字签名。署名无法单独验证身份或授予第三方材料的再许可权。请勿代替别人署名。共同创作时，优先由每位作者分别提交。如使用 `Co-authored-by`，须保留每位共同作者本人提供的匹配署名并核验各自的 CLA。不要用压缩合并抹去其他作者的署名。

## 维护者核验

在可信的主分支上使用以下命令。安装只在当前仓库生效。贡献者模式安装 `commit-msg`，维护者模式额外安装 `reference-transaction`，在 `main` 接收提交前逐条检查作者、共同作者、署名和协议登记，覆盖快进合并。项目发起人 `shy3130 <shy3130@qq.com>` 提交自有作品仍须署名，无须与自己签署 CLA。

```sh
python3 Scripts/contributions.py install --maintainer
```

每次手工核实签署人身份、授权能力、提交邮箱、适用提交及附件，确认接受协议后，方可执行登记。对于通过 GitHub PR 评论区电子签署的个人小改动，也可使用 `approve-esign` 将已核验的评论链接写入本地登记表。下列姓名、路径和链接仅为示例。

```sh
python3 Scripts/contributions.py approve 'Example <user@example.org>' "$HOME/Private/Tenon/Example-signed.pdf"
python3 Scripts/contributions.py approve-esign 'Example <user@example.org>' "https://github.com/shy3130/tenon/pull/1#issuecomment-123456"
python3 Scripts/contributions.py check main..feature
```

在 GitHub 上，[`.github/workflows/dco.yml`](.github/workflows/dco.yml) 与 [`.github/workflows/cla.yml`](.github/workflows/cla.yml) 会自动对每个 PR 检查 `Signed-off-by`（DCO）及 CLA 签署状态：

- 首次提交 PR 的外部贡献者在评论区回复确认语后，签署记录自动存放在独立的 `cla-signatures` 分支（`signatures/v1.0.json`），不污染 `main` 历史。
- 仓库公开或升级 GitHub Pro 后，在分支保护规则中将 `Tenon DCO (Signed-off-by)` 和 `Tenon CLA` 设为必过状态检查即可硬性拦截未签署的 PR。

登记命令只把 Git 身份、协议版本、核验日期和文件摘要保存在本地 Git 目录下的 `tenon-cla.json`。摘要用于比对原件，无法验证签名真伪。请在仓库外受控备份原件、确认记录和登记表。停止接收某人未来贡献时，保留历史证据并从当前登记表移除对应身份。检查既有历史时需结合当时的授权记录。

安装程序将检查脚本复制到 Git 的私有钩子目录，不覆盖其他工具的同名钩子。审核脚本更新后需重新安装。新克隆不会继承本机钩子和登记表。将来使用托管平台时，应在可信环境中配置合并前检查和分支保护。不要执行外部贡献分支提供的脚本来读取私有记录。技术检查无法防止冒名、伪造署名或本地禁用钩子，维护者仍须核对实际贡献来源。

## 发布前

- 执行 `python3 Scripts/test-contributions.py` 和 [构建与测试](README.md#构建与测试) 中的检查。
- GPL 发布时保留版权、许可证、修改记录及免责说明。通过网络提供二进制下载时，建议在同一位置同时提供相应版本的完整源代码和构建脚本，确保接收人能取得对应源码。
- 商业发布前核对所有贡献及第三方材料的授权范围，确认已签署商业许可及授权确认单。缺少再许可权的材料须移除、替换或另获授权。
