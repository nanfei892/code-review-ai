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
