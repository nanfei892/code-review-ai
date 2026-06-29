package com.zsm.codereviewai;

import org.springframework.boot.SpringApplication;
import org.springframework.boot.autoconfigure.SpringBootApplication;
import org.springframework.context.annotation.EnableAspectJAutoProxy;

@SpringBootApplication
@EnableAspectJAutoProxy(exposeProxy = true)
public class CodeReviewAiApplication {

    public static void main(String[] args) {
        SpringApplication.run(CodeReviewAiApplication.class, args);
    }

}
