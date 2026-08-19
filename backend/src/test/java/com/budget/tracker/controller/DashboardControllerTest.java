package com.budget.tracker.controller;

import com.budget.tracker.model.Category;
import com.budget.tracker.model.Category.CategoryType;
import com.budget.tracker.model.Transaction;
import com.budget.tracker.model.Transaction.TransactionType;
import com.budget.tracker.model.User;
import com.budget.tracker.repository.BudgetRepository;
import com.budget.tracker.repository.CategoryRepository;
import com.budget.tracker.repository.TransactionRepository;
import com.budget.tracker.repository.UserRepository;
import com.budget.tracker.security.JwtUtil;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.boot.test.autoconfigure.web.servlet.AutoConfigureMockMvc;
import org.springframework.boot.test.context.SpringBootTest;
import org.springframework.test.context.ActiveProfiles;
import org.springframework.test.web.servlet.MockMvc;

import java.math.BigDecimal;
import java.time.LocalDate;

import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.get;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.*;

@SpringBootTest
@AutoConfigureMockMvc
@ActiveProfiles("h2")
class DashboardControllerTest {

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

    private User testUser;
    private Category incomeCat;
    private Category expenseCat;
    private String token;

    @BeforeEach
    void setUp() {
        txRepo.deleteAll();
        budgetRepo.deleteAll();
        catRepo.deleteAll();
        userRepo.deleteAll();

        testUser = userRepo.save(User.builder()
                .name("Dash User")
                .email("dash@example.com")
                .password("password")
                .build());
        incomeCat = catRepo.save(Category.builder()
                .name("Salary")
                .type(CategoryType.INCOME)
                .user(testUser)
                .build());
        expenseCat = catRepo.save(Category.builder()
                .name("Shopping")
                .type(CategoryType.EXPENSE)
                .user(testUser)
                .build());
        token = jwtUtil.generateToken(testUser.getEmail(), testUser.getId());
    }

    @Test
    void testGetMonthlyStats() throws Exception {
        txRepo.save(Transaction.builder()
                .amount(new BigDecimal("5000.00"))
                .description("Monthly Salary")
                .date(LocalDate.of(2025, 8, 1))
                .type(TransactionType.INCOME)
                .category(incomeCat)
                .user(testUser)
                .build());

        txRepo.save(Transaction.builder()
                .amount(new BigDecimal("1200.00"))
                .description("Groceries & Clothes")
                .date(LocalDate.of(2025, 8, 5))
                .type(TransactionType.EXPENSE)
                .category(expenseCat)
                .user(testUser)
                .build());

        mockMvc.perform(get("/api/dashboard/stats/2025/8")
                .header("Authorization", "Bearer " + token))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.income").value(5000.00))
                .andExpect(jsonPath("$.expense").value(1200.00))
                .andExpect(jsonPath("$.balance").value(3800.00));
    }

    @Test
    void testGetMonthlyTrend() throws Exception {
        mockMvc.perform(get("/api/dashboard/trend")
                .header("Authorization", "Bearer " + token))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.length()").value(6));
    }
}
