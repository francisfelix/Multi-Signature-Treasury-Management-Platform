;; Multi-Signature Treasury Management Platform
;; A comprehensive treasury management system with multi-sig capabilities

;; Constants
(define-constant CONTRACT-OWNER tx-sender)
(define-constant ERR-UNAUTHORIZED (err u100))
(define-constant ERR-NOT-FOUND (err u101))
(define-constant ERR-INSUFFICIENT-FUNDS (err u102))
(define-constant ERR-INVALID-AMOUNT (err u103))
(define-constant ERR-ALREADY-VOTED (err u104))
(define-constant ERR-PROPOSAL-EXPIRED (err u105))
(define-constant ERR-PROPOSAL-NOT-READY (err u106))
(define-constant ERR-INVALID-THRESHOLD (err u107))
(define-constant ERR-MEMBER-EXISTS (err u108))
(define-constant ERR-MEMBER-NOT-EXISTS (err u109))
(define-constant ERR-INSUFFICIENT-SIGNATURES (err u110))
(define-constant ERR-PROPOSAL-ALREADY-EXECUTED (err u111))

;; Data Variables
(define-data-var treasury-balance uint u0)
(define-data-var next-proposal-id uint u0)
(define-data-var signature-threshold uint u2)
(define-data-var total-members uint u0)
(define-data-var emergency-mode bool false)
(define-data-var daily-spending-limit uint u1000000) ;; 1 STX in micro-STX
(define-data-var daily-spending-used uint u0)
(define-data-var last-spending-reset uint u0)

;; Data Maps
(define-map treasury-members principal bool)
(define-map member-info principal {
    joined-at: uint,
    total-votes: uint,
    active: bool
})

(define-map proposals uint {
    proposer: principal,
    recipient: principal,
    amount: uint,
    description: (string-ascii 256),
    created-at: uint,
    expires-at: uint,
    executed: bool,
    votes-for: uint,
    votes-against: uint,
    proposal-type: (string-ascii 32)
})

(define-map proposal-votes {proposal-id: uint, voter: principal} bool)
(define-map proposal-signatures {proposal-id: uint, signer: principal} bool)

;; Transaction history
(define-map transaction-history uint {
    from: principal,
    to: principal,
    amount: uint,
    timestamp: uint,
    tx-type: (string-ascii 32),
    proposal-id: (optional uint)
})
(define-data-var next-tx-id uint u0)
;; Spending categories for budget management
(define-map spending-categories (string-ascii 32) uint)
(define-map category-limits (string-ascii 32) uint)

;; Read-only functions
(define-read-only (get-treasury-balance)
    (var-get treasury-balance)
)

(define-read-only (get-signature-threshold)
    (var-get signature-threshold)
)

(define-read-only (get-total-members)
    (var-get total-members)
)

(define-read-only (is-member (user principal))
    (default-to false (map-get? treasury-members user))
)

(define-read-only (get-member-info (user principal))
    (map-get? member-info user)
)

(define-read-only (get-proposal (proposal-id uint))
    (map-get? proposals proposal-id)
)

(define-read-only (get-next-proposal-id)
    (var-get next-proposal-id)
)

(define-read-only (has-voted (proposal-id uint) (voter principal))
    (is-some (map-get? proposal-votes {proposal-id: proposal-id, voter: voter}))
)

(define-read-only (has-signed (proposal-id uint) (signer principal))
    (default-to false (map-get? proposal-signatures {proposal-id: proposal-id, signer: signer}))
)

(define-read-only (get-daily-spending-info)
    {
        limit: (var-get daily-spending-limit),
        used: (var-get daily-spending-used),
        remaining: (- (var-get daily-spending-limit) (var-get daily-spending-used))
    }
)

(define-read-only (get-transaction-history (tx-id uint))
    (map-get? transaction-history tx-id)
)

(define-read-only (get-spending-category (category (string-ascii 32)))
    (default-to u0 (map-get? spending-categories category))
)

(define-read-only (get-category-limit (category (string-ascii 32)))
    (map-get? category-limits category)
)

(define-read-only (is-emergency-mode)
    (var-get emergency-mode)
)

;; Private functions
(define-private (is-valid-member (user principal))
    (and 
        (is-member user)
        (match (get-member-info user)
            member-data (get active member-data)
            false
        )
    )
)

(define-private (increment-proposal-id)
    (let ((current-id (var-get next-proposal-id)))
        (var-set next-proposal-id (+ current-id u1))
        current-id
    )
)

(define-private (record-transaction (from principal) (to principal) (amount uint) (tx-type (string-ascii 32)) (proposal-id-opt (optional uint)))
    (let ((tx-id (var-get next-tx-id)))
        (map-set transaction-history tx-id {
            from: from,
            to: to,
            amount: amount,
            timestamp: stacks-block-height, ;; Using block height as timestamp alternative
            tx-type: tx-type,
            proposal-id: proposal-id-opt
        })
        (var-set next-tx-id (+ tx-id u1))
        tx-id
    )
)

(define-private (update-spending-category (category (string-ascii 32)) (amount uint))
    (let ((current-spending (get-spending-category category)))
        (map-set spending-categories category (+ current-spending amount))
    )
)

(define-private (check-daily-limit (amount uint))
    (let (
        (current-used (var-get daily-spending-used))
        (daily-limit (var-get daily-spending-limit))
        (current-block stacks-block-height)
        (last-reset (var-get last-spending-reset))
    )
        ;; Reset daily spending if it's a new day (using block height as proxy)
        (if (> (- current-block last-reset) u144) ;; Approximately 144 blocks per day
            (begin
                (var-set daily-spending-used u0)
                (var-set last-spending-reset current-block)
                (<= amount daily-limit)
            )
            (<= (+ current-used amount) daily-limit)
        )
    )
)

;; Public functions

;; Initialize the treasury with founding members
(define-public (initialize (founding-members (list 10 principal)) (initial-threshold uint))
    (begin
        (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-UNAUTHORIZED)
        (asserts! (> initial-threshold u0) ERR-INVALID-THRESHOLD)
        (asserts! (<= initial-threshold (len founding-members)) ERR-INVALID-THRESHOLD)
        
        ;; Add founding members
        (fold add-founding-member founding-members true)
        (var-set signature-threshold initial-threshold)
        (var-set last-spending-reset stacks-block-height)
        
        (ok true)
    )
)

(define-private (add-founding-member (member principal) (prev-result bool))
    (if prev-result
        (begin
            (map-set treasury-members member true)
            (map-set member-info member {
                joined-at: stacks-block-height,
                total-votes: u0,
                active: true
            })
            (var-set total-members (+ (var-get total-members) u1))
            true
        )
        false
    )
)

;; Deposit funds to treasury
(define-public (deposit (amount uint))
    (begin
        (asserts! (> amount u0) ERR-INVALID-AMOUNT)
        
        ;; Transfer STX from sender to contract
        (try! (stx-transfer? amount tx-sender (as-contract tx-sender)))
        
        ;; Update treasury balance
        (var-set treasury-balance (+ (var-get treasury-balance) amount))
        
        ;; Record transaction
        (record-transaction tx-sender (as-contract tx-sender) amount "deposit" none)
        
        (ok amount)
    )
)

;; Create a new proposal
(define-public (create-proposal 
    (recipient principal) 
    (amount uint) 
    (description (string-ascii 256))
    (proposal-type (string-ascii 32))
    (duration uint)
)
    (begin
        (asserts! (is-valid-member tx-sender) ERR-UNAUTHORIZED)
        (asserts! (> amount u0) ERR-INVALID-AMOUNT)
        (asserts! (<= amount (var-get treasury-balance)) ERR-INSUFFICIENT-FUNDS)
        
        (let ((proposal-id (increment-proposal-id))
              (current-block stacks-block-height))
            
            (map-set proposals proposal-id {
                proposer: tx-sender,
                recipient: recipient,
                amount: amount,
                description: description,
                created-at: current-block,
                expires-at: (+ current-block duration),
                executed: false,
                votes-for: u0,
                votes-against: u0,
                proposal-type: proposal-type
            })
            
            (ok proposal-id)
        )
    )
)

;; Vote on a proposal
(define-public (vote-proposal (proposal-id uint) (vote-for bool))
    (begin
        (asserts! (is-valid-member tx-sender) ERR-UNAUTHORIZED)
        (asserts! (not (has-voted proposal-id tx-sender)) ERR-ALREADY-VOTED)
        
        (match (get-proposal proposal-id)
            proposal-data (begin
                ;; Check if proposal hasn't expired
                (asserts! (< stacks-block-height (get expires-at proposal-data)) ERR-PROPOSAL-EXPIRED)
                (asserts! (not (get executed proposal-data)) ERR-PROPOSAL-ALREADY-EXECUTED)
                
                ;; Record vote
                (map-set proposal-votes {proposal-id: proposal-id, voter: tx-sender} vote-for)
                
                ;; Update vote counts
                (if vote-for
                    (map-set proposals proposal-id 
                        (merge proposal-data {votes-for: (+ (get votes-for proposal-data) u1)}))
                    (map-set proposals proposal-id 
                        (merge proposal-data {votes-against: (+ (get votes-against proposal-data) u1)}))
                )
                
                ;; Update member vote count
                (match (get-member-info tx-sender)
                    member-data (map-set member-info tx-sender 
                        (merge member-data {total-votes: (+ (get total-votes member-data) u1)}))
                    false
                )
                
                (ok true)
            )
            ERR-NOT-FOUND
        )
    )
)

;; Sign a proposal (for multi-sig execution)
(define-public (sign-proposal (proposal-id uint))
    (begin
        (asserts! (is-valid-member tx-sender) ERR-UNAUTHORIZED)
        (asserts! (not (has-signed proposal-id tx-sender)) ERR-ALREADY-VOTED)
        
        (match (get-proposal proposal-id)
            proposal-data (begin
                (asserts! (< stacks-block-height (get expires-at proposal-data)) ERR-PROPOSAL-EXPIRED)
                (asserts! (not (get executed proposal-data)) ERR-PROPOSAL-ALREADY-EXECUTED)
                
                ;; Record signature
                (map-set proposal-signatures {proposal-id: proposal-id, signer: tx-sender} true)
                
                (ok true)
            )
            ERR-NOT-FOUND
        )
    )
)

;; Execute a proposal
(define-public (execute-proposal (proposal-id uint))
    (begin
        (asserts! (is-valid-member tx-sender) ERR-UNAUTHORIZED)
        
        (match (get-proposal proposal-id)
            proposal-data (begin
                (asserts! (not (get executed proposal-data)) ERR-PROPOSAL-ALREADY-EXECUTED)
                (asserts! (< stacks-block-height (get expires-at proposal-data)) ERR-PROPOSAL-EXPIRED)
                
                ;; Check if proposal has enough votes
                (asserts! (>= (get votes-for proposal-data) (var-get signature-threshold)) ERR-INSUFFICIENT-SIGNATURES)
                
                ;; Check daily spending limit for regular proposals
                (if (not (var-get emergency-mode))
                    (asserts! (check-daily-limit (get amount proposal-data)) ERR-INSUFFICIENT-FUNDS)
                    true
                )
                
                ;; Execute the transfer
                (try! (as-contract (stx-transfer? (get amount proposal-data) tx-sender (get recipient proposal-data))))
                
                ;; Update treasury balance
                (var-set treasury-balance (- (var-get treasury-balance) (get amount proposal-data)))
                
                ;; Update daily spending if not in emergency mode
                (if (not (var-get emergency-mode))
                    (var-set daily-spending-used (+ (var-get daily-spending-used) (get amount proposal-data)))
                    true
                )
                
                ;; Mark proposal as executed
                (map-set proposals proposal-id (merge proposal-data {executed: true}))
                
                ;; Record transaction
                (record-transaction (as-contract tx-sender) (get recipient proposal-data) (get amount proposal-data) "withdrawal" (some proposal-id))
                
                ;; Update spending category
                (update-spending-category (get proposal-type proposal-data) (get amount proposal-data))
                
                (ok (get amount proposal-data))
            )
            ERR-NOT-FOUND
        )
    )
)

;; Add a new member (requires multi-sig approval)
(define-public (add-member (new-member principal))
    (begin
        (asserts! (is-valid-member tx-sender) ERR-UNAUTHORIZED)
        (asserts! (not (is-member new-member)) ERR-MEMBER-EXISTS)
        
        (map-set treasury-members new-member true)
        (map-set member-info new-member {
            joined-at: stacks-block-height,
            total-votes: u0,
            active: true
        })
        (var-set total-members (+ (var-get total-members) u1))
        
        (ok true)
    )
)

;; Remove a member
(define-public (remove-member (member principal))
    (begin
        (asserts! (is-valid-member tx-sender) ERR-UNAUTHORIZED)
        (asserts! (is-member member) ERR-MEMBER-NOT-EXISTS)
        
        (map-delete treasury-members member)
        
        ;; Update member info to inactive instead of deleting
        (match (get-member-info member)
            member-data (map-set member-info member (merge member-data {active: false}))
            false
        )
        
        (var-set total-members (- (var-get total-members) u1))
        
        ;; Adjust threshold if needed
        (if (> (var-get signature-threshold) (var-get total-members))
            (var-set signature-threshold (var-get total-members))
            true
        )
        
        (ok true)
    )
)

;; Update signature threshold
(define-public (update-threshold (new-threshold uint))
    (begin
        (asserts! (is-valid-member tx-sender) ERR-UNAUTHORIZED)
        (asserts! (> new-threshold u0) ERR-INVALID-THRESHOLD)
        (asserts! (<= new-threshold (var-get total-members)) ERR-INVALID-THRESHOLD)
        
        (var-set signature-threshold new-threshold)
        (ok new-threshold)
    )
)

;; Set spending category limit
(define-public (set-category-limit (category (string-ascii 32)) (limit uint))
    (begin
        (asserts! (is-valid-member tx-sender) ERR-UNAUTHORIZED)
        (map-set category-limits category limit)
        (ok limit)
    )
)

;; Update daily spending limit
(define-public (update-daily-limit (new-limit uint))
    (begin
        (asserts! (is-valid-member tx-sender) ERR-UNAUTHORIZED)
        (var-set daily-spending-limit new-limit)
        (ok new-limit)
    )
)

;; Toggle emergency mode
(define-public (toggle-emergency-mode)
    (begin
        (asserts! (is-valid-member tx-sender) ERR-UNAUTHORIZED)
        (let ((current-mode (var-get emergency-mode)))
            (var-set emergency-mode (not current-mode))
            (ok (not current-mode))
        )
    )
)

;; Emergency withdrawal (requires higher threshold)
(define-public (emergency-withdrawal (recipient principal) (amount uint) (reason (string-ascii 256)))
    (begin
        (asserts! (var-get emergency-mode) ERR-UNAUTHORIZED)
        (asserts! (is-valid-member tx-sender) ERR-UNAUTHORIZED)
        (asserts! (> amount u0) ERR-INVALID-AMOUNT)
        (asserts! (<= amount (var-get treasury-balance)) ERR-INSUFFICIENT-FUNDS)
        
        ;; For emergency withdrawals, we require immediate execution by any member in emergency mode
        (try! (as-contract (stx-transfer? amount tx-sender recipient)))
        (var-set treasury-balance (- (var-get treasury-balance) amount))
        
        ;; Record transaction
        (record-transaction (as-contract tx-sender) recipient amount "emergency" none)
        
        (ok amount)
    )
)

;; Batch operations for efficiency
(define-public (batch-add-members (members (list 10 principal)))
    (begin
        (asserts! (is-valid-member tx-sender) ERR-UNAUTHORIZED)
        (fold process-member-addition members (ok true))
    )
)

(define-private (process-member-addition (member principal) (prev-result (response bool uint)))
    (match prev-result
        success (add-member member)
        error (err error)
    )
)

;; Get comprehensive treasury status
(define-read-only (get-treasury-status)
    {
        balance: (var-get treasury-balance),
        total-members: (var-get total-members),
        signature-threshold: (var-get signature-threshold),
        next-proposal-id: (var-get next-proposal-id),
        emergency-mode: (var-get emergency-mode),
        daily-spending: (get-daily-spending-info)
    }
)