package main

import "fmt"

func SendOne(ch chan int) {
	ch <- 7
}

func ProbeChannel() int {
	ch := make(chan int, 1)
	SendOne(ch)
	return <-ch
}

func main() {
	fmt.Println(ProbeChannel())
}
