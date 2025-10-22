package main

import (
	"fmt"
	"log"
	"net/http"
)

func healthHandler(w http.ResponseWriter, r *http.Request) {
	w.WriteHeader(http.StatusOK)
	fmt.Fprint(w, "OK")
}

func main() {
	http.HandleFunc("/health", healthHandler)

	log.Println("Health check service starting on port 8082")
	log.Fatal(http.ListenAndServe(":8082", nil))
}
