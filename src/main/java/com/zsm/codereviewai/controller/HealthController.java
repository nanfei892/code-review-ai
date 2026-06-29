package com.zsm.codereviewai.controller;

import com.zsm.codereviewai.common.BaseResponse;
import com.zsm.codereviewai.common.ResultUtils;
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

    @GetMapping("/check2")
    public BaseResponse<String> healthCheck2() {
        return ResultUtils.success("ok");
    }

}
