class Pet {
  final String id, name, owner, species, breed;
  final int age;
  final double distance, x, y;
  const Pet(
    this.id,
    this.name,
    this.owner,
    this.species,
    this.breed,
    this.age,
    this.distance,
    this.x,
    this.y,
  );
}

enum VisibilityMode { approximate, friends, invisible }
