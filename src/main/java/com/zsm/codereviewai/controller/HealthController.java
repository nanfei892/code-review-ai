package com.zsm.codereviewai.controller;

import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RestController;

/**
 * @author zsm
 */
@RestController
@RequestMapping("/health")
public class HealthController {

    @GetMapping("/check")
    public String healthCheck() {
        return "ok";
    }

}
