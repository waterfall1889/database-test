# 使用 MCR 镜像（Docker Hub 在部分网络环境下拉取超时）
FROM mcr.microsoft.com/openjdk/jdk:17-ubuntu

ARG YCSB_VERSION=0.17.0
WORKDIR /opt

COPY maven-settings.xml /root/.m2/settings.xml

RUN apt-get update && apt-get install -y git maven curl python3 libleveldb-dev libsnappy-dev g++ \
    && ln -sf /usr/bin/python3 /usr/bin/python \
    && git clone --branch ${YCSB_VERSION} --depth 1 \
       https://github.com/brianfrankcooper/YCSB.git \
    && cd YCSB \
    && (mvn clean package -pl jdbc,redis,rocksdb -am -DskipTests -q \
        || mvn clean package -pl jdbc,redis,rocksdb -am -DskipTests -q \
        || mvn clean package -pl jdbc,redis,rocksdb -am -DskipTests -q) \
    && apt-get clean && rm -rf /var/lib/apt/lists/*

# 打包为 distribution 布局，避免每次 run 时再调 Maven
RUN cd /opt/YCSB \
    && mkdir -p lib jdbc-binding/lib redis-binding/lib rocksdb-binding/lib \
    && tar xzf jdbc/target/ycsb-jdbc-binding-0.17.0.tar.gz -C /tmp \
    && cp /tmp/ycsb-jdbc-binding-0.17.0/lib/*.jar lib/ \
    && cp lib/jdbc-binding-0.17.0.jar jdbc-binding/lib/ \
    && tar xzf redis/target/ycsb-redis-binding-0.17.0.tar.gz -C /tmp \
    && cp /tmp/ycsb-redis-binding-0.17.0/lib/*.jar redis-binding/lib/ \
    && tar xzf rocksdb/target/ycsb-rocksdb-binding-0.17.0.tar.gz -C /tmp \
    && cp /tmp/ycsb-rocksdb-binding-0.17.0/lib/*.jar rocksdb-binding/lib/ \
    && cp /tmp/ycsb-rocksdb-binding-0.17.0/lib/slf4j*.jar lib/ \
    && rm -rf /tmp/ycsb-jdbc-binding-0.17.0 /tmp/ycsb-redis-binding-0.17.0 /tmp/ycsb-rocksdb-binding-0.17.0 \
    && rm -f pom.xml

# YCSB 0.17.0 的 bin/ycsb 为 Python2 语法，转换为 Python3
RUN apt-get update && apt-get install -y --no-install-recommends python3-lib2to3 \
    && cd /opt/YCSB && python3 -m lib2to3 -w bin/ycsb && sed -i '1s/python/python3/' bin/ycsb \
    && sed -i 's/io.BytesIO()/io.StringIO()/g' bin/ycsb \
    && rm -f bin/ycsb.bak \
    && apt-get clean && rm -rf /var/lib/apt/lists/*

# 额外 JDBC 驱动（MySQL / PostgreSQL / SQLite）
COPY lib/*.jar /opt/YCSB/jdbc-binding/lib/

ENV YCSB_HOME=/opt/YCSB
WORKDIR /opt/YCSB
ENTRYPOINT ["bin/ycsb"]
CMD ["-help"]
