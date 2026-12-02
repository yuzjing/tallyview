# ==========================================
# 第一阶段：基于 uv 的隔离编译阶段
# ==========================================
FROM docker.io/library/python:3.13-alpine AS builder

# 引入极速包管理器 uv
COPY --from=ghcr.io/astral-sh/uv:latest /uv /usr/local/bin/uv

COPY version.toml /tmp/version.toml

# 创建隔离虚拟环境，编译安装后彻底剥离二进制调试符号
RUN apk add --no-cache gcc g++ musl-dev m4 flex bison git binutils && \
    uv venv /opt/venv && \
    python3 -c "import tomllib; data = tomllib.load(open('/tmp/version.toml', 'rb')); open('/tmp/req.txt', 'w').write('\n'.join(f'{k}=={v}' for k, v in data['components'].items()))" && \
    uv pip install --python /opt/venv/bin/python --no-cache --no-compile -r /tmp/req.txt && \
    # 1. 核心瘦身：剥离所有 C/Rust 扩展库 (.so) 的 DWARF 调试符号
    find /opt/venv -type f -name "*.so*" -exec strip --strip-unneeded {} + 2>/dev/null || true && \
    # 2. 清理静态库、头文件、测试与缓存
    find /opt/venv -type f \( -name "*.a" -o -name "*.la" \) -delete && \
    find /opt/venv -type d \( -name "tests" -o -name "test" -o -name "__pycache__" -o -name "include" \) -exec rm -rf {} + 2>/dev/null || true
    # 3. 【可选激进瘦身 · 再省 ~30MB】只保留 root / 英文 / 中文 babel locale 数据 (取消注释即可启用)
    # && find /opt/venv/lib/python3.13/site-packages/babel/locale-data -type f -name "*.dat" \
    #     ! -name "root.dat" ! -name "en*.dat" ! -name "zh*.dat" -delete 2>/dev/null || true

# ==========================================
# 第二阶段：极简纯净运行阶段 (对齐 UID 65532)
# ==========================================
FROM docker.io/library/python:3.13-alpine

RUN rm -rf \
    /usr/local/lib/python3.13/ensurepip \
    /usr/local/lib/python3.13/idlelib \
    /usr/local/lib/python3.13/pydoc_data \
    /usr/local/lib/python3.13/tkinter \
    /usr/local/lib/python3.13/turtledemo \
    /usr/local/lib/python3.13/unittest \
    /usr/local/lib/python3.13/site-packages/pip* \
    /usr/local/bin/pip* \
    /root/.cache /tmp/* && \
    # ⭐️ 对齐 distroless nonroot (65532:65532)，消除共享卷 :U 权属覆写冲突
    addgroup -g 65532 -S tally && \
    adduser -u 65532 -S -G tally -h /app -s /sbin/nologin tally && \
    mkdir -p /app /data && \
    chown -R 65532:65532 /app /data

COPY --from=builder --chown=65532:65532 /opt/venv /opt/venv

ENV PATH="/opt/venv/bin:$PATH" \
    PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1 \
    FAVA_HOST="0.0.0.0" \
    FAVA_PORT="5000" \
    BEANCOUNT_FILE="/data/main.bean" \
    TZ="Asia/Shanghai"

USER 65532:65532
WORKDIR /app
EXPOSE 5000

CMD ["sh", "-c", "exec fava ${FAVA_PREFIX:+--prefix \"$FAVA_PREFIX\"} \"${BEANCOUNT_FILE}\""]
