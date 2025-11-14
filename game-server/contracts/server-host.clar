;; Decentralized Game Server Hosting Platform
;; A robust smart contract for hosting and managing game servers

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-unauthorized (err u102))
(define-constant err-invalid-price (err u103))
(define-constant err-insufficient-funds (err u104))
(define-constant err-server-inactive (err u105))
(define-constant err-already-exists (err u106))
(define-constant err-invalid-capacity (err u107))
(define-constant err-server-full (err u108))
(define-constant err-not-renter (err u109))
(define-constant err-already-rated (err u110))

;; Data Variables
(define-data-var platform-fee-percentage uint u5)
(define-data-var total-servers uint u0)
(define-data-var total-rentals uint u0)

;; Server status constants
(define-constant status-active u1)
(define-constant status-inactive u2)
(define-constant status-maintenance u3)

;; Data Maps
(define-map servers
    uint
    {
        host: principal,
        name: (string-ascii 50),
        description: (string-ascii 200),
        price-per-hour: uint,
        max-players: uint,
        current-players: uint,
        total-capacity: uint,
        status: uint,
        rating-sum: uint,
        rating-count: uint,
        total-earnings: uint,
        created-at: uint
    }
)

(define-map rentals
    uint
    {
        server-id: uint,
        renter: principal,
        start-block: uint,
        end-block: uint,
        total-paid: uint,
        is-active: bool
    }
)

(define-map server-renters
    {server-id: uint, renter: principal}
    {rental-id: uint, slots-used: uint}
)

(define-map user-ratings
    {server-id: uint, user: principal}
    bool
)

(define-map host-earnings
    principal
    uint
)

;; Read-only functions
(define-read-only (get-server (server-id uint))
    (map-get? servers server-id)
)

(define-read-only (get-rental (rental-id uint))
    (map-get? rentals rental-id)
)

(define-read-only (get-server-rating (server-id uint))
    (match (map-get? servers server-id)
        server (if (> (get rating-count server) u0)
                   (ok (/ (get rating-sum server) (get rating-count server)))
                   (ok u0))
        err-not-found
    )
)

(define-read-only (get-host-earnings (host principal))
    (default-to u0 (map-get? host-earnings host))
)

(define-read-only (get-platform-fee)
    (var-get platform-fee-percentage)
)

(define-read-only (get-total-servers)
    (var-get total-servers)
)

(define-read-only (is-server-available (server-id uint))
    (match (map-get? servers server-id)
        server (ok (and 
                    (is-eq (get status server) status-active)
                    (< (get current-players server) (get total-capacity server))
                   ))
        err-not-found
    )
)

;; Private functions
(define-private (calculate-platform-fee (amount uint))
    (/ (* amount (var-get platform-fee-percentage)) u100)
)

(define-private (calculate-host-payment (amount uint))
    (- amount (calculate-platform-fee amount))
)

;; Public functions
(define-public (register-server (name (string-ascii 50)) (description (string-ascii 200)) 
                                 (price-per-hour uint) (max-players uint) (total-capacity uint))
    (let
        (
            (server-id (+ (var-get total-servers) u1))
        )
        (asserts! (> price-per-hour u0) err-invalid-price)
        (asserts! (> total-capacity u0) err-invalid-capacity)
        (asserts! (> max-players u0) err-invalid-capacity)
        
        (map-set servers server-id {
            host: tx-sender,
            name: name,
            description: description,
            price-per-hour: price-per-hour,
            max-players: max-players,
            current-players: u0,
            total-capacity: total-capacity,
            status: status-active,
            rating-sum: u0,
            rating-count: u0,
            total-earnings: u0,
            created-at: block-height
        })
        
        (var-set total-servers server-id)
        (ok server-id)
    )
)

(define-public (rent-server (server-id uint) (duration-blocks uint) (slots uint))
    (let
        (
            (server (unwrap! (map-get? servers server-id) err-not-found))
            (rental-id (+ (var-get total-rentals) u1))
            (total-cost (* (get price-per-hour server) duration-blocks))
            (host-payment (calculate-host-payment total-cost))
        )
        (asserts! (is-eq (get status server) status-active) err-server-inactive)
        (asserts! (<= (+ (get current-players server) slots) (get total-capacity server)) err-server-full)
        (asserts! (> slots u0) err-invalid-capacity)
        
        (try! (stx-transfer? total-cost tx-sender (as-contract tx-sender)))
        (try! (as-contract (stx-transfer? host-payment tx-sender (get host server))))
        
        (map-set rentals rental-id {
            server-id: server-id,
            renter: tx-sender,
            start-block: block-height,
            end-block: (+ block-height duration-blocks),
            total-paid: total-cost,
            is-active: true
        })
        
        (map-set server-renters {server-id: server-id, renter: tx-sender} 
                 {rental-id: rental-id, slots-used: slots})
        
        (map-set servers server-id (merge server {
            current-players: (+ (get current-players server) slots),
            total-earnings: (+ (get total-earnings server) host-payment)
        }))
        
        (map-set host-earnings (get host server) 
                 (+ (get-host-earnings (get host server)) host-payment))
        
        (var-set total-rentals rental-id)
        (ok rental-id)
    )
)

(define-public (end-rental (rental-id uint))
    (let
        (
            (rental (unwrap! (map-get? rentals rental-id) err-not-found))
            (server (unwrap! (map-get? servers (get server-id rental)) err-not-found))
            (renter-info (unwrap! (map-get? server-renters 
                                   {server-id: (get server-id rental), renter: (get renter rental)}) 
                                   err-not-found))
        )
        (asserts! (is-eq tx-sender (get renter rental)) err-unauthorized)
        (asserts! (get is-active rental) err-server-inactive)
        
        (map-set rentals rental-id (merge rental {is-active: false}))
        
        (map-set servers (get server-id rental) (merge server {
            current-players: (- (get current-players server) (get slots-used renter-info))
        }))
        
        (ok true)
    )
)

(define-public (rate-server (server-id uint) (rating uint))
    (let
        (
            (server (unwrap! (map-get? servers server-id) err-not-found))
            (renter-info (map-get? server-renters {server-id: server-id, renter: tx-sender}))
        )
        (asserts! (is-some renter-info) err-not-renter)
        (asserts! (<= rating u5) err-invalid-price)
        (asserts! (>= rating u1) err-invalid-price)
        (asserts! (is-none (map-get? user-ratings {server-id: server-id, user: tx-sender})) err-already-rated)
        
        (map-set servers server-id (merge server {
            rating-sum: (+ (get rating-sum server) rating),
            rating-count: (+ (get rating-count server) u1)
        }))
        
        (map-set user-ratings {server-id: server-id, user: tx-sender} true)
        (ok true)
    )
)

(define-public (update-server-status (server-id uint) (new-status uint))
    (let
        (
            (server (unwrap! (map-get? servers server-id) err-not-found))
        )
        (asserts! (is-eq tx-sender (get host server)) err-unauthorized)
        (asserts! (or (is-eq new-status status-active) 
                      (or (is-eq new-status status-inactive) 
                          (is-eq new-status status-maintenance))) 
                  err-invalid-price)
        
        (map-set servers server-id (merge server {status: new-status}))
        (ok true)
    )
)

(define-public (update-server-price (server-id uint) (new-price uint))
    (let
        (
            (server (unwrap! (map-get? servers server-id) err-not-found))
        )
        (asserts! (is-eq tx-sender (get host server)) err-unauthorized)
        (asserts! (> new-price u0) err-invalid-price)
        
        (map-set servers server-id (merge server {price-per-hour: new-price}))
        (ok true)
    )
)

(define-public (set-platform-fee (new-fee uint))
    (begin
        (asserts! (is-eq tx-sender contract-owner) err-owner-only)
        (asserts! (<= new-fee u20) err-invalid-price)
        (var-set platform-fee-percentage new-fee)
        (ok true)
    )
)

(define-public (withdraw-contract-balance)
    (let
        (
            (balance (stx-get-balance (as-contract tx-sender)))
        )
        (asserts! (is-eq tx-sender contract-owner) err-owner-only)
        (as-contract (stx-transfer? balance tx-sender contract-owner))
    )
)