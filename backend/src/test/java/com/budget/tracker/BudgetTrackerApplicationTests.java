package com.budget.tracker;

import org.junit.jupiter.api.Test;
import org.springframework.boot.test.context.SpringBootTest;
import org.springframework.test.context.ActiveProfiles;

@SpringBootTest
@ActiveProfiles("h2")
class BudgetTrackerApplicationTests {

    @Test
    void contextLoads() {
        // Verifies Spring Boot Application Context loads successfully
    }
}
