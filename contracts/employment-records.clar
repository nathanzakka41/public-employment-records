;; Public Employment Records Smart Contract
;; Maintains transparent and verifiable work history for public sector employees

;; Constants
(define-constant CONTRACT-OWNER tx-sender)
(define-constant ERR-NOT-AUTHORIZED (err u100))
(define-constant ERR-RECORD-NOT-FOUND (err u101))
(define-constant ERR-RECORD-ALREADY-EXISTS (err u102))
(define-constant ERR-INVALID-DATES (err u103))
(define-constant ERR-AGENCY-NOT-REGISTERED (err u104))
(define-constant ERR-RECORD-ALREADY-ENDED (err u105))
(define-constant ERR-INVALID-RATING (err u106))
(define-constant ERR-RECORD-SUSPENDED (err u107))
(define-constant ERR-INVALID-SALARY (err u108))

;; Data Variables
(define-data-var record-counter uint u0)
(define-data-var agency-counter uint u0)
(define-data-var review-counter uint u0)

;; Data Maps

;; Employment record structure
(define-map employment-records
  { record-id: uint }
  {
    employee: principal,
    agency-id: uint,
    position-title: (string-ascii 100),
    department: (string-ascii 100),
    start-date: uint,
    end-date: (optional uint),
    salary: uint,
    employment-type: (string-ascii 50),
    location: (string-ascii 100),
    verified: bool,
    verified-by: (optional principal),
    verification-date: (optional uint),
    active: bool,
    suspended: bool,
    created-at: uint
  }
)

;; Employee to records mapping for history tracking
(define-map employee-records
  { employee: principal, index: uint }
  { record-id: uint }
)

;; Track number of records per employee
(define-map employee-record-count
  { employee: principal }
  { count: uint }
)

;; Government agency registry
(define-map agencies
  { agency-id: uint }
  {
    agency-name: (string-ascii 100),
    agency-code: (string-ascii 20),
    jurisdiction: (string-ascii 100),
    contact-principal: principal,
    active: bool,
    registered-at: uint
  }
)

;; Agency authorization for verifiers
(define-map authorized-verifiers
  { verifier: principal, agency-id: uint }
  { authorized: bool, authorized-at: uint }
)

;; Performance reviews
(define-map performance-reviews
  { review-id: uint }
  {
    record-id: uint,
    reviewer: principal,
    rating: uint,
    review-period-start: uint,
    review-period-end: uint,
    comments: (string-ascii 500),
    submitted-at: uint
  }
)

;; Track reviews per record
(define-map record-reviews
  { record-id: uint, index: uint }
  { review-id: uint }
)

(define-map record-review-count
  { record-id: uint }
  { count: uint }
)

;; Public Functions

;; Register a new employment record
(define-public (register-employment
    (employee principal)
    (agency-id uint)
    (position-title (string-ascii 100))
    (department (string-ascii 100))
    (start-date uint)
    (salary uint)
    (employment-type (string-ascii 50))
    (location (string-ascii 100)))
  (let
    (
      (new-record-id (+ (var-get record-counter) u1))
      (current-count (default-to u0 (get count (map-get? employee-record-count { employee: employee }))))
    )
    ;; Validate agency exists
    (asserts! (is-some (map-get? agencies { agency-id: agency-id })) ERR-AGENCY-NOT-REGISTERED)
    ;; Validate salary
    (asserts! (> salary u0) ERR-INVALID-SALARY)
    
    ;; Create employment record
    (map-set employment-records
      { record-id: new-record-id }
      {
        employee: employee,
        agency-id: agency-id,
        position-title: position-title,
        department: department,
        start-date: start-date,
        end-date: none,
        salary: salary,
        employment-type: employment-type,
        location: location,
        verified: false,
        verified-by: none,
        verification-date: none,
        active: true,
        suspended: false,
        created-at: stacks-block-height
      }
    )
    
    ;; Update employee records mapping
    (map-set employee-records
      { employee: employee, index: current-count }
      { record-id: new-record-id }
    )
    
    ;; Update employee record count
    (map-set employee-record-count
      { employee: employee }
      { count: (+ current-count u1) }
    )
    
    ;; Increment record counter
    (var-set record-counter new-record-id)
    
    (ok new-record-id)
  )
)

;; End an employment record
(define-public (end-employment (record-id uint) (end-date uint))
  (let
    (
      (record (unwrap! (map-get? employment-records { record-id: record-id }) ERR-RECORD-NOT-FOUND))
    )
    ;; Only employee or contract owner can end employment
    (asserts! (or (is-eq tx-sender (get employee record)) (is-eq tx-sender CONTRACT-OWNER)) ERR-NOT-AUTHORIZED)
    ;; Check if already ended
    (asserts! (get active record) ERR-RECORD-ALREADY-ENDED)
    ;; Validate end date is after start date
    (asserts! (> end-date (get start-date record)) ERR-INVALID-DATES)
    
    ;; Update record
    (map-set employment-records
      { record-id: record-id }
      (merge record {
        end-date: (some end-date),
        active: false
      })
    )
    
    (ok true)
  )
)

;; Verify an employment record
(define-public (verify-record (record-id uint))
  (let
    (
      (record (unwrap! (map-get? employment-records { record-id: record-id }) ERR-RECORD-NOT-FOUND))
      (agency-id (get agency-id record))
    )
    ;; Check if sender is authorized verifier for this agency
    (asserts! (is-authorized-verifier-for-agency tx-sender agency-id) ERR-NOT-AUTHORIZED)
    ;; Check record is not suspended
    (asserts! (not (get suspended record)) ERR-RECORD-SUSPENDED)
    
    ;; Update verification status
    (map-set employment-records
      { record-id: record-id }
      (merge record {
        verified: true,
        verified-by: (some tx-sender),
        verification-date: (some stacks-block-height)
      })
    )
    
    (ok true)
  )
)

;; Submit a performance review
(define-public (submit-performance-review
    (record-id uint)
    (rating uint)
    (review-period-start uint)
    (review-period-end uint)
    (comments (string-ascii 500)))
  (let
    (
      (record (unwrap! (map-get? employment-records { record-id: record-id }) ERR-RECORD-NOT-FOUND))
      (new-review-id (+ (var-get review-counter) u1))
      (current-review-count (default-to u0 (get count (map-get? record-review-count { record-id: record-id }))))
      (agency-id (get agency-id record))
    )
    ;; Check authorization
    (asserts! (is-authorized-verifier-for-agency tx-sender agency-id) ERR-NOT-AUTHORIZED)
    ;; Validate rating (1-100)
    (asserts! (and (>= rating u1) (<= rating u100)) ERR-INVALID-RATING)
    ;; Validate dates
    (asserts! (> review-period-end review-period-start) ERR-INVALID-DATES)
    
    ;; Create review
    (map-set performance-reviews
      { review-id: new-review-id }
      {
        record-id: record-id,
        reviewer: tx-sender,
        rating: rating,
        review-period-start: review-period-start,
        review-period-end: review-period-end,
        comments: comments,
        submitted-at: stacks-block-height
      }
    )
    
    ;; Link review to record
    (map-set record-reviews
      { record-id: record-id, index: current-review-count }
      { review-id: new-review-id }
    )
    
    ;; Update review count
    (map-set record-review-count
      { record-id: record-id }
      { count: (+ current-review-count u1) }
    )
    
    ;; Increment review counter
    (var-set review-counter new-review-id)
    
    (ok new-review-id)
  )
)

;; Register a government agency
(define-public (register-agency
    (agency-name (string-ascii 100))
    (agency-code (string-ascii 20))
    (jurisdiction (string-ascii 100))
    (contact-principal principal))
  (let
    (
      (new-agency-id (+ (var-get agency-counter) u1))
    )
    ;; Only contract owner can register agencies
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-NOT-AUTHORIZED)
    
    ;; Create agency
    (map-set agencies
      { agency-id: new-agency-id }
      {
        agency-name: agency-name,
        agency-code: agency-code,
        jurisdiction: jurisdiction,
        contact-principal: contact-principal,
        active: true,
        registered-at: stacks-block-height
      }
    )
    
    ;; Increment agency counter
    (var-set agency-counter new-agency-id)
    
    (ok new-agency-id)
  )
)

;; Add an authorized verifier for an agency
(define-public (add-authorized-verifier (verifier principal) (agency-id uint))
  (let
    (
      (agency (unwrap! (map-get? agencies { agency-id: agency-id }) ERR-AGENCY-NOT-REGISTERED))
    )
    ;; Only contract owner or agency contact can add verifiers
    (asserts! (or (is-eq tx-sender CONTRACT-OWNER) (is-eq tx-sender (get contact-principal agency))) ERR-NOT-AUTHORIZED)
    
    ;; Authorize verifier
    (map-set authorized-verifiers
      { verifier: verifier, agency-id: agency-id }
      { authorized: true, authorized-at: stacks-block-height }
    )
    
    (ok true)
  )
)

;; Remove verifier authorization
(define-public (remove-authorized-verifier (verifier principal) (agency-id uint))
  (let
    (
      (agency (unwrap! (map-get? agencies { agency-id: agency-id }) ERR-AGENCY-NOT-REGISTERED))
    )
    ;; Only contract owner or agency contact can remove verifiers
    (asserts! (or (is-eq tx-sender CONTRACT-OWNER) (is-eq tx-sender (get contact-principal agency))) ERR-NOT-AUTHORIZED)
    
    ;; Remove authorization
    (map-set authorized-verifiers
      { verifier: verifier, agency-id: agency-id }
      { authorized: false, authorized-at: stacks-block-height }
    )
    
    (ok true)
  )
)

;; Suspend a record (for disputes or investigations)
(define-public (suspend-record (record-id uint))
  (let
    (
      (record (unwrap! (map-get? employment-records { record-id: record-id }) ERR-RECORD-NOT-FOUND))
    )
    ;; Only contract owner can suspend records
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-NOT-AUTHORIZED)
    
    ;; Suspend record
    (map-set employment-records
      { record-id: record-id }
      (merge record { suspended: true })
    )
    
    (ok true)
  )
)

;; Unsuspend a record
(define-public (unsuspend-record (record-id uint))
  (let
    (
      (record (unwrap! (map-get? employment-records { record-id: record-id }) ERR-RECORD-NOT-FOUND))
    )
    ;; Only contract owner can unsuspend records
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-NOT-AUTHORIZED)
    
    ;; Unsuspend record
    (map-set employment-records
      { record-id: record-id }
      (merge record { suspended: false })
    )
    
    (ok true)
  )
)

;; Update agency status
(define-public (update-agency-status (agency-id uint) (active bool))
  (let
    (
      (agency (unwrap! (map-get? agencies { agency-id: agency-id }) ERR-AGENCY-NOT-REGISTERED))
    )
    ;; Only contract owner can update agency status
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-NOT-AUTHORIZED)
    
    ;; Update status
    (map-set agencies
      { agency-id: agency-id }
      (merge agency { active: active })
    )
    
    (ok true)
  )
)

;; Read-Only Functions

;; Get employment record by ID
(define-read-only (get-employment-record (record-id uint))
  (map-get? employment-records { record-id: record-id })
)

;; Get employee's complete work history
(define-read-only (get-employee-history (employee principal))
  (let
    (
      (record-count (default-to u0 (get count (map-get? employee-record-count { employee: employee }))))
    )
    (ok {
      total-records: record-count,
      employee: employee
    })
  )
)

;; Get specific record from employee history by index
(define-read-only (get-employee-record-by-index (employee principal) (index uint))
  (map-get? employee-records { employee: employee, index: index })
)

;; Get agency information
(define-read-only (get-agency-info (agency-id uint))
  (map-get? agencies { agency-id: agency-id })
)

;; Check if principal is authorized verifier for agency
(define-read-only (is-authorized-verifier (verifier principal) (agency-id uint))
  (default-to false (get authorized (map-get? authorized-verifiers { verifier: verifier, agency-id: agency-id })))
)

;; Get performance review
(define-read-only (get-performance-review (review-id uint))
  (map-get? performance-reviews { review-id: review-id })
)

;; Get review by record and index
(define-read-only (get-record-review-by-index (record-id uint) (index uint))
  (map-get? record-reviews { record-id: record-id, index: index })
)

;; Get total number of reviews for a record
(define-read-only (get-record-review-count (record-id uint))
  (default-to u0 (get count (map-get? record-review-count { record-id: record-id })))
)

;; Get total employment records in system
(define-read-only (get-total-records)
  (ok (var-get record-counter))
)

;; Get total agencies registered
(define-read-only (get-total-agencies)
  (ok (var-get agency-counter))
)

;; Get total performance reviews
(define-read-only (get-total-reviews)
  (ok (var-get review-counter))
)

;; Calculate total service years for an employee
(define-read-only (calculate-service-years (employee principal))
  (let
    (
      (record-count (default-to u0 (get count (map-get? employee-record-count { employee: employee }))))
    )
    (ok record-count)
  )
)

;; Get contract owner
(define-read-only (get-contract-owner)
  (ok CONTRACT-OWNER)
)

;; Private Functions

;; Check if verifier is authorized for specific agency
(define-private (is-authorized-verifier-for-agency (verifier principal) (agency-id uint))
  (let
    (
      (auth-record (map-get? authorized-verifiers { verifier: verifier, agency-id: agency-id }))
    )
    (match auth-record
      record (get authorized record)
      false
    )
  )
)

;; title: employment-records
;; version:
;; summary:
;; description:

;; traits
;;

;; token definitions
;;

;; constants
;;

;; data vars
;;

;; data maps
;;

;; public functions
;;

;; read only functions
;;

;; private functions
;;

