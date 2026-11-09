
# LFS, 子模组


# 创建新的仓库, 提交

## 简答模式
1. **在github上创建仓库**
2. **git clone克隆下来**
3. **git add添加文件**
4. **git commit -m "", 提交**
5. **git remote set-url origin git@github.com:Name/repositories.git: 配置SSH模式**
6. **git push origin main**

## 添加文件
1. **git add src**
2. **git add -A src**
3. **git add -u src/**: 只添加已跟踪文件的修改和删除, 不添加新文件
4. **git add src/main.c src/tool.c**: 添加特定目录下特定文件
5. **git add src/ include/ tests/**: 添加多个目录
6. **git add -p src/**: 交互式选择目录中的改动




