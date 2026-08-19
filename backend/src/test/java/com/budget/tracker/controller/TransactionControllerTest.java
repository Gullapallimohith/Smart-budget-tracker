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
import java.time.LocalDate;
import java.util.Map;

import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.*;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.*;

@SpringBootTest
@AutoConfigureMockMvc
@ActiveProfiles("h2")
class TransactionControllerTest {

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
                .name("Tx User")
                .email("tx@example.com")
                .password("password")
                .build());
        testCategory = catRepo.save(Category.builder()
                .name("Food")
                .type(CategoryType.EXPENSE)
                .user(testUser)
                .build());
        token = jwtUtil.generateToken(testUser.getEmail(), testUser.getId());
    }

    @Test
    void testGetAllTransactions() throws Exception {
        txRepo.save(Transaction.builder()
                .amount(new BigDecimal("150.00"))
                .description("Lunch")
                .date(LocalDate.now())
                .type(TransactionType.EXPENSE)
                .category(testCategory)
                .user(testUser)
                .build());

        mockMvc.perform(get("/api/transactions")
                .header("Authorization", "Bearer " + token))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$[0].description").value("Lunch"))
                .andExpect(jsonPath("$[0].amount").value(150.00));
    }

    @Test
    void testCreateTransaction() throws Exception {
        Map<String, Object> body = Map.of(
                "amount", "500.00",
                "description", "Salary",
                "date", "2025-08-01",
                "type", "INCOME",
                "categoryId", testCategory.getId()
        );

        mockMvc.perform(post("/api/transactions")
                .header("Authorization", "Bearer " + token)
                .contentType(MediaType.APPLICATION_JSON)
                .content(objectMapper.writeValueAsString(body)))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.description").value("Salary"))
                .andExpect(jsonPath("$.amount").value(500.00));
    }

    @Test
    void testUpdateTransaction() throws Exception {
        Transaction tx = txRepo.save(Transaction.builder()
                .amount(new BigDecimal("100.00"))
                .description("Snacks")
                .date(LocalDate.now())
                .type(TransactionType.EXPENSE)
                .category(testCategory)
                .user(testUser)
                .build());

        Map<String, Object> body = Map.of(
                "amount", "120.00",
                "description", "Snacks Updated",
                "date", "2025-08-02",
                "type", "EXPENSE",
                "categoryId", testCategory.getId()
        );

        mockMvc.perform(put("/api/transactions/" + tx.getId())
                .header("Authorization", "Bearer " + token)
                .contentType(MediaType.APPLICATION_JSON)
                .content(objectMapper.writeValueAsString(body)))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.description").value("Snacks Updated"))
                .andExpect(jsonPath("$.amount").value(120.00));
    }

    @Test
    void testDeleteTransaction() throws Exception {
        Transaction tx = txRepo.save(Transaction.builder()
                .amount(new BigDecimal("50.00"))
                .description("Coffee")
                .date(LocalDate.now())
                .type(TransactionType.EXPENSE)
                .category(testCategory)
                .user(testUser)
                .build());

        mockMvc.perform(delete("/api/transactions/" + tx.getId())
                .header("Authorization", "Bearer " + token))
                .andExpect(status().isNoContent());
    }
}
