# CodeReview AI — 完整需求 & 实施指南

> **一句话：** 提交代码片段 → AI 自动多维度评审 → 结构化报告 + 历史留存  
> **技术栈：** SpringBoot 3.3 + Java 21 + LangChain4j + MySQL 8 + MyBatisPlus + Sa-Token + Redis + Vue3 + TS + Vite

---

## 一、项目总览

```
┌──────────────────────────────────────────────────────┐
│  CodeReview AI v1.0                                  │
│  "提交代码 → AI 多维评审 → 报告留存"                 │
├──────────────────────────────────────────────────────┤
│  用户故事：                                          │
│  作为一个开发者，我粘贴一段代码，系统用 AI 从        │
│  代码规范、安全漏洞、性能隐患、Bug 风险 4 个维度     │
│  并行评审，最后生成一份结构化评审报告，记录到历史中。 │
├──────────────────────────────────────────────────────┤
│  核心实体：User / Review / CodeSnippet / ReviewReport │
└──────────────────────────────────────────────────────┘
```

---

## 二、功能模块 & 技术覆盖矩阵

| 模块 | 功能点 | 覆盖技术 |
|------|--------|----------|
| **1. 用户系统** | 注册/登录/GitHub OAuth | Sa-Token、AOP 切面日志、MySQL |
| **2. 代码提交** | 代码粘贴、语言选择、文件上传 | Vue3 TS Monaco Editor |
| **3. AI 评审引擎** | 多维并行评审、结构化输出 | 虚拟线程、`CompletableFuture`、LangChain4j Structured Prompt + Function Calling |
| **4. 评审历史** | 分页查询、详情回看 | MyBatisPlus 分页、Redis 缓存 |
| **5. 监控统计** | 评审耗时、API 调用计数 | AOP 环绕通知、Redis 计数器 |
| **6. 限流保护** | 同一用户 1 秒内只允许 1 次评审请求 | 自定义注解 + AOP + Redis |

---

## 三、技术架构

```
┌─────────────────────────────────────────────┐
│                  Nginx (optional)           │
├─────────────────────────────────────────────┤
│              Vue3 + TS + Vite               │  ← 端口 5173
│    Monaco Editor / ECharts / Element Plus   │
├─────────────────────────────────────────────┤
│        SpringBoot 3 + Java 21               │  ← 端口 8080
│  ┌──────────┐  ┌──────────┐  ┌───────────┐ │
│  │Sa-Token  │  │ AOP 层   │  │ 虚拟线程   │ │
│  │ 认证鉴权  │  │ 日志/限流 │  │ 并行评审   │ │
│  ├──────────┤  ├──────────┤  ├───────────┤ │
│  │Controller│→  │ Service  │→ │ Repository│ │
│  └──────────┘  └──────────┘  └───────────┘ │
│              │ LangChain4j │               │
│              │ OpenAI API  │               │
├─────────────────────────────────────────────┤
│        MySQL 8.0          Redis 7          │
└─────────────────────────────────────────────┘
```

---

## 四、数据库设计（4 张核心表）

> **设计原则：** 单一数据源（去掉冗余 JSON）、关键字段索引覆盖、反范式冗余加速查询。

```sql
-- 字符集统一 utf8mb4，引擎统一 InnoDB

-- ============================================
-- 1. 用户表
-- ============================================
CREATE TABLE t_user (
    id            BIGINT AUTO_INCREMENT PRIMARY KEY,
    username      VARCHAR(64)  NOT NULL,
    password      VARCHAR(128) DEFAULT NULL,          -- BCrypt，OAuth用户为NULL
    nickname      VARCHAR(64)  DEFAULT NULL,          -- 显示名称
    email         VARCHAR(128) DEFAULT NULL,
    avatar        VARCHAR(255) DEFAULT NULL,
    github_id     VARCHAR(64)  DEFAULT NULL,          -- GitHub OAuth
    status        VARCHAR(16)  NOT NULL DEFAULT 'ACTIVE', -- ACTIVE / DISABLED
    last_login_at DATETIME     DEFAULT NULL,
    created_at    DATETIME     NOT NULL DEFAULT CURRENT_TIMESTAMP,
    updated_at    DATETIME     NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
    UNIQUE KEY uk_username (username),
    UNIQUE KEY uk_github_id (github_id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- ============================================
-- 2. 评审记录表（核心）
-- ============================================
CREATE TABLE t_review (
    id                BIGINT AUTO_INCREMENT PRIMARY KEY,
    user_id           BIGINT       NOT NULL,
    language          VARCHAR(32)  NOT NULL,            -- java / python / go ...
    source_code       MEDIUMTEXT   NOT NULL,
    source_code_hash  CHAR(64)     NOT NULL,            -- SHA-256，去重 + 缓存命中
    status            VARCHAR(16)  NOT NULL DEFAULT 'PENDING',  -- PENDING / PROCESSING / DONE / FAILED
    avg_score         DECIMAL(3,1) DEFAULT NULL,        -- 4维平均分（从t_review_item聚合后回写）
    ai_model          VARCHAR(64)  DEFAULT NULL,        -- gpt-4o / deepseek-chat ...
    total_duration_ms BIGINT       DEFAULT NULL,
    error_message     VARCHAR(512) DEFAULT NULL,        -- 失败原因
    created_at        DATETIME     NOT NULL DEFAULT CURRENT_TIMESTAMP,
    updated_at        DATETIME     NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
    INDEX idx_review_user (user_id, created_at DESC),
    INDEX idx_review_status (status),
    UNIQUE KEY uk_code_hash (user_id, source_code_hash)  -- 同一用户相同代码不重复评审
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- ============================================
-- 3. 评审维度明细表（虚拟线程各自写一行）
-- ============================================
CREATE TABLE t_review_item (
    id          BIGINT AUTO_INCREMENT PRIMARY KEY,
    review_id   BIGINT       NOT NULL,
    user_id     BIGINT       NOT NULL,                  -- 冗余：方便按用户查各维度统计
    dimension   VARCHAR(32)  NOT NULL,                  -- CODE_STYLE / SECURITY / PERFORMANCE / BUG_RISK
    score       TINYINT      DEFAULT NULL,              -- 1-10
    issues      JSON         DEFAULT NULL,              -- [{"title":"...","line":10,"severity":"high"}]
    suggestions JSON         DEFAULT NULL,              -- [{"title":"...","before":"...","after":"..."}]
    raw_content TEXT         DEFAULT NULL,              -- AI原始返回（调试/回放用，可配置不存）
    duration_ms BIGINT       DEFAULT NULL,
    created_at  DATETIME     NOT NULL DEFAULT CURRENT_TIMESTAMP,
    updated_at  DATETIME     NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
    INDEX idx_item_review (review_id),
    INDEX idx_item_user_dim (user_id, dimension, created_at DESC)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- ============================================
-- 4. 操作日志表（Day 2 @OperationLog 切面写入）
-- ============================================
CREATE TABLE t_operation_log (
    id          BIGINT AUTO_INCREMENT PRIMARY KEY,
    user_id     BIGINT       DEFAULT NULL,
    username    VARCHAR(64)  DEFAULT NULL,
    module      VARCHAR(64)  DEFAULT NULL,              -- 操作模块
    operation   VARCHAR(128) DEFAULT NULL,              -- 操作描述
    method      VARCHAR(255) DEFAULT NULL,              -- 类名.方法名
    args        TEXT         DEFAULT NULL,              -- 请求参数 JSON
    result      TEXT         DEFAULT NULL,              -- 返回结果（截断）
    duration_ms BIGINT       DEFAULT NULL,
    ip          VARCHAR(45)  DEFAULT NULL,
    created_at  DATETIME     NOT NULL DEFAULT CURRENT_TIMESTAMP,
    INDEX idx_op_log_user (user_id, created_at DESC),
    INDEX idx_op_log_time (created_at)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;
```

### 🎯 关键设计决策速查

| 决策 | 原因 |
|------|------|
| **不用 `review_result` JSON** | 单一数据源，`t_review_item` 存明细，`avg_score` 回写汇总。面试可讲"避免双写一致性问题" |
| **`t_review_item` 冗余 `user_id`** | 反范式设计，免 JOIN 查"我的安全维度历史得分" |
| **`source_code_hash` + 唯一索引** | 代码去重 + Redis 缓存 key。面试可讲"SHA-256 定长索引比 MEDIUMTEXT 直接比较快几个数量级" |
| **`issues` / `suggestions` 用 JSON 而非 TEXT** | 结构化存储，MySQL 支持 `JSON_EXTRACT` 查询，前端直接渲染 |
| **密码允许 NULL** | OAuth 用户不需要密码 |
| **`t_operation_log` 独立一张表** | 不对业务表产生写压力，可定期归档/清理 |

---

## 五、API 设计

| 方法 | 路径 | 说明 |
|------|------|------|
| `POST` | `/api/auth/register` | 注册 |
| `POST` | `/api/auth/login` | 登录（返回 Sa-Token token） |
| `GET` | `/api/auth/me` | 当前用户信息 |
| `POST` | `/api/review/submit` | 提交代码评审（核心接口） |
| `GET` | `/api/review/{id}` | 查看评审详情 |
| `GET` | `/api/review/history?page=1&size=10` | 评审历史分页 |
| `GET` | `/api/stats/overview` | 用户统计（评审次数、耗时、AI调用） |

---

## 六、项目目录结构

```
code-review-ai/
├── src/main/java/com/example/codereview/
│   ├── CodeReviewApplication.java
│   ├── config/
│   │   ├── LangChain4jConfig.java        # AI 模型配置
│   │   ├── SaTokenConfig.java            # Sa-Token 路由鉴权
│   │   ├── RedisConfig.java              # Redis 序列化
│   │   └── VirtualThreadConfig.java      # 虚拟线程执行器
│   ├── controller/
│   │   ├── AuthController.java
│   │   ├── ReviewController.java
│   │   └── StatsController.java
│   ├── service/
│   │   ├── AuthService.java
│   │   ├── ReviewService.java
│   │   └── ReviewEngine.java             # 核心引擎 —— 并行评审
│   ├── aspect/
│   │   ├── OperationLogAspect.java       # 操作日志
│   │   └── RateLimitAspect.java          # 限流切面
│   ├── annotation/
│   │   ├── OperationLog.java
│   │   └── RateLimit.java
│   ├── mapper/
│   │   ├── UserMapper.java
│   │   ├── ReviewMapper.java
│   │   ├── ReviewItemMapper.java
│   │   └── OperationLogMapper.java
│   ├── entity/
│   │   ├── User.java
│   │   ├── Review.java
│   │   ├── ReviewItem.java
│   │   └── OperationLog.java
│   ├── dto/                              # Record 类型！
│   │   ├── LoginDTO.java
│   │   ├── ReviewSubmitDTO.java
│   │   └── ReviewVO.java
│   ├── common/
│   │   ├── R.java                        # 统一响应
│   │   ├── GlobalExceptionHandler.java   # 全局异常
│   │   └── BeanReflectUtils.java         # 反射工具
│   └── constant/
│       └── ReviewDimension.java          # 评审维度枚举
├── src/main/resources/
│   ├── application.yml
│   └── prompt/                           # Prompt 模板（可选）
└── code-review-frontend/                 # Vue3 前端
```

---

## 七、分步实施计划（Day 1 → Day 9）

---

### 📅 Day 1：项目骨架 + 基础配置

**你要做的：**

1. Spring Initializr / `mvn archetype:generate` 创建 SpringBoot 3.3 项目，Java 21
2. `pom.xml` 引入所有依赖
3. `application.yml` 配好 MySQL、Redis、Sa-Token、LangChain4j
4. 创建统一响应类 `R<T>`、异常处理 `GlobalExceptionHandler`
5. 跑通 `HelloController`

**关键依赖：**

```xml
<!-- Boot 核心 -->
<dependency>
    <groupId>org.springframework.boot</groupId>
    <artifactId>spring-boot-starter-web</artifactId>
</dependency>

<!-- MyBatisPlus -->
<dependency>
    <groupId>com.baomidou</groupId>
    <artifactId>mybatis-plus-spring-boot3-starter</artifactId>
    <version>3.5.7</version>
</dependency>

<!-- Sa-Token -->
<dependency>
    <groupId>cn.dev33</groupId>
    <artifactId>sa-token-spring-boot3-starter</artifactId>
    <version>1.38.0</version>
</dependency>

<!-- LangChain4j -->
<dependency>
    <groupId>dev.langchain4j</groupId>
    <artifactId>langchain4j-open-ai</artifactId>
    <version>0.35.0</version>
</dependency>

<!-- Redis -->
<dependency>
    <groupId>org.springframework.boot</groupId>
    <artifactId>spring-boot-starter-data-redis</artifactId>
</dependency>

<!-- AOP -->
<dependency>
    <groupId>org.springframework.boot</groupId>
    <artifactId>spring-boot-starter-aop</artifactId>
</dependency>
```

**面试可讲：**
> "项目构建使用 SpringBoot 3.3 + Java 21，充分利用了 Java 21 的虚拟线程、Record 类型做 DTO、Pattern Matching 简化代码。"

---

### 📅 Day 2：Sa-Token 认证 + AOP 操作日志

**你要做的：**

1. Sa-Token 配置 + `StpUtil` 登录/注册
2. 自定义 `@OperationLog` 注解
3. `OperationLogAspect` 切面 + 存入数据库
4. 用户 CRUD 接口打通

**关键代码 — @OperationLog 注解 + AOP 切面：**

```java
// 1. 自定义注解
@Target(ElementType.METHOD)
@Retention(RetentionPolicy.RUNTIME)
public @interface OperationLog {
    String value();           // 操作描述
    boolean saveArgs() default true;   // 是否记录参数
    boolean saveResult() default false;
}

// 2. 切面
@Aspect
@Component
@Slf4j
public class OperationLogAspect {

    @Around("@annotation(opLog)")
    public Object around(ProceedingJoinPoint joinPoint, OperationLog opLog) throws Throwable {
        long start = System.currentTimeMillis();
        Object result = joinPoint.proceed();
        long elapsed = System.currentTimeMillis() - start;

        log.info("[{}] 耗时 {}ms", opLog.value(), elapsed);
        // 可异步存库
        return result;
    }
}

// 3. 使用
@OperationLog("用户提交代码评审")
@PostMapping("/review/submit")
public R<ReviewVO> submit(@RequestBody ReviewSubmitDTO dto) { ... }
```

**面试可讲：**
> "我用 AOP 做一个可插拔的操作日志系统——运行时动态代理非侵入式地拦截方法调用，比在每个方法里手动写 log 优雅太多了。"

---

### 📅 Day 3-4：LangChain4j AI 评审引擎 ⭐（核心）

**你要做的：**

1. 配置 `ChatLanguageModel` Bean（OpenAI / DeepSeek 兼容）
2. 写好 4 个维度的 Prompt Template
3. 单维度评审跑通
4. 前端 Mock 调通

**关键代码 — LangChain4j 配置 + Prompt 模板：**

```java
@Configuration
public class LangChain4jConfig {

    @Bean
    public ChatLanguageModel chatLanguageModel(
            @Value("${langchain4j.openai.api-key}") String apiKey) {
        return OpenAiChatModel.builder()
            .apiKey(apiKey)
            .modelName("gpt-4o")           // 或 deepseek-chat
            .temperature(0.3)              // 评审场景，低温度更稳定
            .timeout(Duration.ofSeconds(60))
            .build();
    }
}
```

```java
// 评审 Service — 单维度评审
@Service
public class ReviewEngine {

    private final ChatLanguageModel model;

    public ReviewItem reviewDimension(String sourceCode, String dimension) {
        String prompt = switch (dimension) {
            case "CODE_STYLE" -> """
                你是资深代码规范专家。请评审以下代码的命名规范、注释质量、代码结构。
                输出 JSON: {"score": 1-10, "issues": [...], "suggestions": [...]}
                代码：\n%s""";
            case "SECURITY" -> """
                你是安全专家。请评审以下代码的安全漏洞（SQL注入、XSS、敏感信息泄露等）。
                输出 JSON: {"score": 1-10, "issues": [...], "suggestions": [...]}
                代码：\n%s""";
            case "PERFORMANCE" -> """
                你是性能优化专家。请评审以下代码的性能问题（N+1查询、内存泄漏、不合理的循环等）。
                输出 JSON: {"score": 1-10, "issues": [...], "suggestions": [...]}
                代码：\n%s""";
            case "BUG_RISK" -> """
                你是Bug检测专家。请评审以下代码的潜在Bug（空指针、边界条件、异常处理缺失等）。
                输出 JSON: {"score": 1-10, "issues": [...], "suggestions": [...]}
                代码：\n%s""";
            default -> throw new IllegalArgumentException("Unknown dimension: " + dimension);
        };

        String aiResponse = model.generate(prompt.formatted(sourceCode));
        return parseJsonToReviewItem(aiResponse, dimension);
    }
}
```

**面试可讲：**
> "LangChain4j 封装了与 LLM 的交互，我不用手写 HttpClient 调 OpenAI API。项目中用了 Prompt Template 做不同评审维度的提示词工程，temperature 设为 0.3 保证评审结果的一致性。"

---

### 📅 Day 5：虚拟线程并行评审 ⭐（核心）

**你要做的：**

1. 用虚拟线程并行跑 4 个维度的评审
2. `CompletableFuture` 编排 — 4 维全完成后聚合报告
3. 超时控制 + 降级
4. 对比：虚拟线程 vs 传统线程池的性能差异

**关键代码 — 虚拟线程 + CompletableFuture 并行评审：**

```java
@Service
public class ReviewEngine {
    private final ChatLanguageModel model;

    // Java 21 虚拟线程执行器
    private final ExecutorService virtualThreadExecutor = 
        Executors.newVirtualThreadPerTaskExecutor();

    /**
     * 并行评审 — 4个维度同时走AI，用虚拟线程
     * 面试必讲：虚拟线程 vs 平台线程 vs 线程池
     */
    public ReviewResult reviewParallel(String sourceCode, String language) {
        var dimensions = List.of("CODE_STYLE", "SECURITY", "PERFORMANCE", "BUG_RISK");

        // 每个维度封装为 Map.Entry，解决 CompletableFuture 无法直接携带维度名的问题
        List<CompletableFuture<ReviewItem>> futures = dimensions.stream()
            .map(dim -> CompletableFuture.supplyAsync(
                () -> reviewDimension(sourceCode, dim),
                virtualThreadExecutor
            )
            .orTimeout(45, TimeUnit.SECONDS)              // ← Java 21 新增！单维度超时
            .exceptionally(ex -> {
                if (ex instanceof TimeoutException) {
                    return ReviewItem.fallback(dim, "评审超时，请稍后重试");
                }
                return ReviewItem.fallback(dim, "评审失败: " + ex.getMessage());
            }))
            .toList();

        // 等待全部完成，收集结果
        List<ReviewItem> items = futures.stream()
            .map(CompletableFuture::join)                  // 此时不会阻塞，因为 orTimeout 已兜底
            .toList();

        return aggregate(items);
    }

    private ReviewResult aggregate(List<ReviewItem> items) {
        double avgScore = items.stream().mapToInt(ReviewItem::getScore).average().orElse(0);
        return new ReviewResult(avgScore, items);
    }
}
```

**面试可讲：**
> "评审 4 个维度并行调 AI——这是典型的 IO 密集型场景。我用 Java 21 虚拟线程，一个维度配一个虚拟线程。与传统线程池 200 个线程相比，虚拟线程几乎没有内存开销，因为它在底层是少量平台线程（Carrier Thread）上调度大量虚拟线程，遇到 IO 阻塞时自动 unmount/mount。这就是 JEP 444 的核心价值。"

---

### 📅 Day 6：Redis 缓存 + 限流注解 ⭐

**你要做的：**

1. Redis 缓存评审结果（`source_code_hash` 做 key，相同代码+语言直接返回）
2. 自定义 `@RateLimit` 注解
3. AOP 切面实现滑动窗口限流
4. 评审历史用 Redis 做热点缓存

**关键代码 — @RateLimit 注解 + AOP 实现：**

```java
// 1. 注解
@Target(ElementType.METHOD)
@Retention(RetentionPolicy.RUNTIME)
public @interface RateLimit {
    int window() default 1;       // 时间窗口（秒）
    int maxRequests() default 1;  // 窗口内最大请求数
    String key() default "";      // Redis key 前缀
}

// 2. AOP 切面实现
@Aspect
@Component
@Slf4j
public class RateLimitAspect {
    @Autowired
    private StringRedisTemplate redisTemplate;

    @Around("@annotation(rateLimit)")
    public Object check(ProceedingJoinPoint jp, RateLimit rateLimit) throws Throwable {
        // 获取用户ID（从 Sa-Token）
        String userId = StpUtil.getLoginIdAsString();
        String key = "rate_limit:" + rateLimit.key() + ":" + userId;

        // Redis 原子操作：INCR + EXPIRE
        Long count = redisTemplate.opsForValue().increment(key);
        if (count == 1) {
            redisTemplate.expire(key, Duration.ofSeconds(rateLimit.window()));
        }

        if (count > rateLimit.maxRequests()) {
            throw new BusinessException("请求太频繁，请稍后再试");
        }

        return jp.proceed();
    }
}

// 3. 使用
@RateLimit(window = 1, maxRequests = 1, key = "review")
@PostMapping("/review/submit")
public R<ReviewVO> submit(@RequestBody ReviewSubmitDTO dto) {
    // 1秒内同一用户只能调1次
}
```

**面试可讲：**
> "限流我用 AOP + Redis INCR 实现的。`@Around` 切面在方法调用前用 Redis 的原子自增做计数器，配合 EXPIRE 做滑动窗口。这比用 Guava RateLimiter 好在分布式场景下也能用，因为 Redis 是共享的。"

---

### 📅 Day 7：反射工具 + MyBatisPlus 进阶

**你要做的：**

1. 反射写一个 `BeanUtils.copyNonNull()`——拷贝非空字段
2. MyBatisPlus 自动填充 + 逻辑删除
3. 分页查询评审历史
4. `JacksonTypeHandler` 处理 JSON 字段

**关键代码 — 反射 copyNonNull：**

```java
/**
 * 用 Java 反射写一个 Bean 工具类
 * 面试可讲：反射原理、getDeclaredFields、setAccessible、MethodHandle 优化
 */
public class BeanReflectUtils {

    public static <T> T copyNonNull(T source, T target) {
        Class<?> clazz = source.getClass();
        // 遍历本类 + 父类的所有字段
        while (clazz != null && clazz != Object.class) {
            for (Field field : clazz.getDeclaredFields()) {
                field.setAccessible(true); // 突破 private
                try {
                    Object value = field.get(source);
                    if (value != null) {
                        // 同一字段名在子类可能被隐藏(很少见),直接用 source field 的引用 set 到 target
                        field.set(target, value);
                    }
                } catch (IllegalAccessException e) {
                    // 理论上 setAccessible(true) 之后不会走到这里，安全忽略
                }
            }
            clazz = clazz.getSuperclass(); // 向上走父类
        }
        return target;
    }
}
```

**面试可讲：**
> "项目中有一个反射工具类做非空字段拷贝——用 `getDeclaredFields()` 遍历本类及父类的所有字段、`setAccessible(true)` 突破 private 封装。注意：同一个 Field 对象直接 set 到 target 就可以，不需要再 `getDeclaredField` 重新查找。性能优化方向：如果追求极致性能，可以把 `Field.get/set` 替换为 `MethodHandle` 或 `LambdaMetaFactory`，一次查找、后续调用无反射开销。"

---

### 📅 Day 8-9：前端 Vue3 + 收尾

**你要做的：**

1. Vue3 + Element Plus 搭建
2. Monaco Editor 代码编辑区
3. 评审结果面板（4 个维度 Tab 展示、评分雷达图）
4. 登录/注册页
5. 整个流程跑通

**前端关键组件：**

```
code-review-frontend/
├── src/
│   ├── views/
│   │   ├── Login.vue              # 登录/注册
│   │   ├── Dashboard.vue          # 首页仪表盘
│   │   ├── ReviewSubmit.vue       # 代码提交 + 实时评审
│   │   └── ReviewHistory.vue      # 历史记录
│   ├── components/
│   │   ├── CodeEditor.vue         # Monaco Editor 封装
│   │   ├── ReviewResult.vue       # 评审结果展示
│   │   ├── ScoreRadar.vue         # 评分雷达图 (ECharts)
│   │   └── AppLayout.vue          # 布局框架
│   ├── api/
│   │   ├── auth.ts
│   │   └── review.ts
│   ├── stores/
│   │   └── user.ts                # Pinia 用户状态
│   └── router/
│       └── index.ts
```

---

## 八、面试自检清单

当你做完项目，下面每个点你都能讲清楚 → 稳了：

| # | 面试官可能问 | 你的回答锚点 |
|---|-------------|------------|
| 1 | "虚拟线程用在哪儿了？" | 4 个维度的 AI 评审并行执行，IO 密集型场景 |
| 2 | "为什么不用传统线程池？" | 虚拟线程零内存开销、JVM 层面调度、更适合 IO 密集 |
| 3 | "AOP 做了哪些事？" | 操作日志（@OperationLog）+ 接口限流（@RateLimit） |
| 4 | "LangChain4j 怎么用的？" | Prompt Template + 结构化输出 JSON、温度控制 |
| 5 | "Redis 做了什么？" | 评审结果缓存、滑动窗口限流计数器 |
| 6 | "Sa-Token 和 Spring Security 的区别？" | 轻量、注解式鉴权、多端登录、不用写 Filter |
| 7 | "反射在哪用了？" | BeanReflectUtils.copyNonNull、@OperationLog 动态获取方法信息 |
| 8 | "怎么保证高并发下的数据一致性？" | Redis INCR 原子操作 + 数据库唯一索引 |
| 9 | "项目遇到的难点？" | AI 返回非标准 JSON 的容错、超时降级策略 |
| 10 | "Java 21 新特性用了哪些？" | 虚拟线程、Record 类型做 DTO、Pattern Matching for switch、SequencedCollection |

---

## 九、启动检查清单

> 做完 Day 1 后，逐项打勾 ✅

- [ ] `mvn spring-boot:run` 启动无报错
- [ ] `http://localhost:8080/api/hello` 返回成功
- [ ] MySQL 连接正常，表自动创建
- [ ] Redis 连接正常，`SET/GET` 测试通过
- [ ] Sa-Token `/api/auth/login` 返回 token
- [ ] LangChain4j 单次调用 AI 成功返回
- [ ] 虚拟线程并行评审 4 个维度全部完成
- [ ] AOP 限流生效，1 秒内重复请求被拦截
- [ ] 前端 Monaco Editor 渲染正常
- [ ] 全流程：注册 → 登录 → 提交代码 → 评审结果 → 历史记录

---

> **祝你从 0 → 1 搭建愉快！每个 Part 遇到问题随时来问 🚀**
