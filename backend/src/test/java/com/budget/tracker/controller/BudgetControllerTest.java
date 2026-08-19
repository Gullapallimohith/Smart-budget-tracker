package com.budget.tracker.controller;

import com.budget.tracker.model.Budget;
import com.budget.tracker.model.Category;
import com.budget.tracker.model.Category.CategoryType;
import com.budget.tracker.model.User;
import com.budget.tracker.repository.BudgetRepository;
import com.budget.tracker.repository.CategoryRepository;
import com.budget.tracker.repository.TransactionRepository;
import com.budget.tracker.repository.UserRepository;
import com.budget.tracker.security.JwtUtil;
import com.fasterxml.jackson.databind.ObjectMapper;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.boot.test.autoconfigure.web.servlet.AutoConfigureMockMvc;
import org.springframework.boot.test.context.SpringBootTest;
import org.springframework.http.MediaType;
import org.springframework.test.context.ActiveProfiles;
import org.springframework.test.web.servlet.MockMvc;

import java.math.BigDecimal;
import java.util.Map;

import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.*;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.*;

@SpringBootTest
@AutoConfigureMockMvc
@ActiveProfiles("h2")
class BudgetControllerTest {

    @Autowired
    private MockMvc mockMvc;

    @Autowired
    private UserRepository userRepo;

    @Autowired
    private CategoryRepository catRepo;

    @Autowired
    private TransactionRepository txRepo;

    @Autowired
    private BudgetRepository budgetRepo;

    @Autowired
    private JwtUtil jwtUtil;

    @Autowired
    private ObjectMapper objectMapper;

    private User testUser;
    private Category testCategory;
    private String token;

    @BeforeEach
    void setUp() {
        txRepo.deleteAll();
        budgetRepo.deleteAll();
        catRepo.deleteAll();
        userRepo.deleteAll();

        testUser = userRepo.save(User.builder()
                .name("Budget User")
                .email("budget@example.com")
                .password("password")
                .build());
        testCategory = catRepo.save(Category.builder()
                .name("Rent")
                .type(CategoryType.EXPENSE)
                .user(testUser)
                .build());
        token = jwtUtil.generateToken(testUser.getEmail(), testUser.getId());
    }

    @Test
    void testGetByMonth() throws Exception {
        budgetRepo.save(Budget.builder()
                .user(testUser)
                .category(testCategory)
                .limitAmount(new BigDecimal("1000.00"))
                .month(8)
                .year(2025)
                .build());

        mockMvc.perform(get("/api/budgets/2025/8")
                .header("Authorization", "Bearer " + token))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$[0].limitAmount").value(1000.00));
    }

    @Test
    void testUpsertBudget() throws Exception {
        Map<String, Object> body = Map.of(
                "categoryId", testCategory.getId(),
                "month", 8,
                "year", 2025,
                "limitAmount", "1500.00"
        );

        mockMvc.perform(post("/api/budgets")
                .header("Authorization", "Bearer " + token)
                .contentType(MediaType.APPLICATION_JSON)
                .content(objectMapper.writeValueAsString(body)))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.limitAmount").value(1500.00));
    }

    @Test
    void testDeleteBudget() throws Exception {
        Budget b = budgetRepo.save(Budget.builder()
                .user(testUser)
                .category(testCategory)
                .limitAmount(new BigDecimal("500.00"))
                .month(8)
                .year(2025)
                .build());

        mockMvc.perform(delete("/api/budgets/" + b.getId())
                .header("Authorization", "Bearer " + token))
                .andExpect(status().isNoContent());
    }
}
